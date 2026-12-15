import ApplicationServices
import CoreGraphics
import Darwin
import DesktopCore
import Dispatch
import Foundation
import Synchronization
import WindowInventory

// Only the serial lane touches the AX handles. No handle or
// Foundation metadata object crosses a queue boundary. At most one cleanup
// can queue behind a stalled scan regardless of start/stop churn.
final class NativeSweep: Sendable {
    private let lane = DispatchQueue(label: "halcyon.shadow.windows", qos: .userInitiated)
    private let cleanupPending = Atomic(false)
    // Only the serial worker acquires this storage. A stalled framework
    // never holds a lock required by the UI or admission path.
    private let book = Mutex(AccessBook())

    func submit(
        _ seed: NativeSeed, at now: Tick, run: ObservationRun,
        deliver: @escaping @MainActor @Sendable (InventoryEvidence) -> Void
    ) {
        lane.async { [self] in
            let evidence: InventoryEvidence = autoreleasepool {
                book.withLock { access in
                    do throws(InventoryIssue) { return try sweep(seed, at: now, run: run, access: &access) }
                    catch { return .failed(at: now, error) }
                }
            }
            DispatchQueue.main.async { deliver(evidence) }
        }
    }

    func retire() {
        guard !cleanupPending.exchange(true, ordering: .acquiringAndReleasing) else { return }
        lane.async { [self] in
            book.withLock { $0 = AccessBook() }
            cleanupPending.store(false, ordering: .releasing)
        }
    }

    private func sweep(_ seed: NativeSeed, at now: Tick, run: ObservationRun, access: inout AccessBook)
        throws(InventoryIssue) -> InventoryEvidence
    {
        dispatchPrecondition(condition: .onQueue(lane))
        guard !run.retired else { throw .disconnected }
        let before = seed.applications.map { process($0.pid) }
        let first = try metadata()
        let denied = !AXIsProcessTrusted()
        var issues: [InventoryIssue] = []
        if denied { issues.append(.permissionDenied) }
        if first == nil { issues.append(.unavailable) }
        let server = first ?? []
        let targets = Set(server.map(\.pid))
        var apps: [ObservedApplication] = []
        var windows: [AccessWindow] = []
        let relevant = zip(seed.applications, before).filter { $0.0.regular || targets.contains($0.0.pid) }
        access.begin(denied ? [] : Set(relevant.map { $0.1 }))
        defer { access.finish() }
        for (app, id) in relevant {
            guard !run.retired else { throw .disconnected }
            let state: AccessibilityState
            if denied { state = .denied }
            else if id.birth == 0 { state = .unavailable }
            else if windows.count >= InventoryEvidence.maxWindows { state = .truncated }
            else if NativeSession.now >= now + 750_000_000 { state = .timedOut }
            else {
                state = access.inspect(id, run: run, deadline: now + 750_000_000, rows: &windows)
                if !access.subscribed(id), !issues.contains(.limitedNotifications) {
                    issues.append(.limitedNotifications)
                }
            }
            apps.append(ObservedApplication(
                process: id, name: app.name, access: state, hidden: app.hidden, frontmost: app.frontmost))
        }
        guard !run.retired else { throw .disconnected }
        // Bracket the slow channel with independently sampled lifetime and
        // metadata evidence. In-flight changes are never a successful cut.
        guard denied == !AXIsProcessTrusted(), try metadata() == first else { throw .invalidated }
        guard before.allSatisfy({ process($0.pid) == $0 }) else { throw .processChanged }
        return InventoryEvidence(
            sampledAt: now, displays: seed.displays, applications: apps, server: server,
            access: windows, issues: issues)
    }

    private func process(_ pid: Int32) -> ProcessIdentity {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout.size(ofValue: info))
        let result = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size)
        guard result == size, info.pbi_pid == UInt32(pid), info.pbi_start_tvsec > 0,
            info.pbi_start_tvsec < UInt64.max / 1_000_000, info.pbi_start_tvusec < 1_000_000
        else { return ProcessIdentity(pid: pid, birth: 0) }
        return ProcessIdentity(pid: pid, birth: info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec)
    }

    private func metadata() throws(InventoryIssue) -> [ServerWindow]? {
        // Read only numeric session metadata. In particular never request an
        // image, screen permission or a window title. Ignore Halcyon's own UI.
        guard let list = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) else {
            return nil
        }
        return try WindowMetadata.decode(list as NSArray, excluding: getpid())
    }
}

// Keep the parser independent of collection so malformed dictionaries,
// irrelevant layers and self-filtering can be exercised without a desktop.
package enum WindowMetadata {
    private static func integer(_ object: Any?) -> Int64? {
        guard let number = object as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return Int64(exactly: number.doubleValue)
    }

    package static func decode(_ list: NSArray, excluding own: Int32) throws(InventoryIssue) -> [ServerWindow] {
        guard list.count <= 8192 else { throw .truncated }
        var rows: [ServerWindow] = []
        for entry in list {
            guard let row = entry as? NSDictionary,
                let level = integer(row[kCGWindowLayer]) else { throw .malformed }
            guard level == 0 else { continue }
            guard let pid = integer(row[kCGWindowOwnerPID]).flatMap(Int32.init(exactly:)), pid > 0 else {
                throw .malformed
            }
            guard pid != own else { continue }
            guard let number = integer(row[kCGWindowNumber]).flatMap(UInt32.init(exactly:)), number != 0 else {
                throw .malformed
            }
            guard rows.count < InventoryEvidence.maxWindows else { throw .truncated }
            let frame = (row[kCGWindowBounds] as? NSDictionary).flatMap {
                CGRect(dictionaryRepresentation: $0)
            }.flatMap(PointRect.init)
            // CGWindow.h defines absence as not ordered on screen. Malformed
            // evidence is different from absence. Opacity is an independent
            // condition and cannot change the reported ordering.
            let ordered = row[kCGWindowIsOnscreen]
            let reported: Bool?
            if let flag = ordered as? NSNumber, CFGetTypeID(flag) == CFBooleanGetTypeID() {
                reported = flag.boolValue
            } else { reported = ordered == nil ? false : nil }
            let transparent: Bool?
            if let opacity = row[kCGWindowAlpha] as? NSNumber, CFGetTypeID(opacity) != CFBooleanGetTypeID(),
               (0.0...1.0).contains(opacity.doubleValue) {
                transparent = opacity.doubleValue == 0
            } else { transparent = nil }
            rows.append(ServerWindow(
                number: number, pid: pid, frame: frame,
                onScreen: reported, transparent: transparent))
        }
        return rows.sorted { $0.number < $1.number }
    }
}
