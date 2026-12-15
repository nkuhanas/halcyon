import ApplicationServices
import CoreFoundation
import DesktopCore
import Foundation
import Synchronization
import WindowInventory

private struct Element: Hashable {
    let handle: AXUIElement
    static func == (lhs: Self, rhs: Self) -> Bool { CFEqual(lhs.handle, rhs.handle) }
    func hash(into hasher: inout Hasher) { hasher.combine(CFHash(handle)) }
}

// Notifications are invalidations only. Each observer registers at process
// scope before its first enumeration. Unsupported notifications rely on the
// bounded bracketed sweep. No pointer into a released context can be invoked.
private final class Watch {
    private struct Target: Sendable {
        let pid: Int32
        let run: ObservationRun
    }
    private static let callbacks = Mutex<[ObjectIdentifier: Target]>([:])
    private let observer: AXObserver
    private(set) var subscribed = true

    init?(_ app: AXUIElement, pid: Int32, run: ObservationRun, deadline: Tick) {
        var created: AXObserver?
        let status = AXObserverCreate(pid, { source, _, event, _ in
            let handle = ObjectIdentifier(source)
            guard let target = Watch.callbacks.withLock({ $0[handle] }) else { return }
            if target.run.retired {
                CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(source), .commonModes)
                return
            }
            // A create/destroy pair can reuse the same number entirely
            // between sweeps. Fence the affected process even on equal cuts.
            let lifetime = CFEqual(event, kAXWindowCreatedNotification as CFString)
                || CFEqual(event, kAXUIElementDestroyedNotification as CFString)
            MainActor.assumeIsolated { target.run.notify(lifetime ? .lifetime(target.pid) : .inventory) }
        }, &created)
        guard status == .success, let created else { return nil }
        observer = created
        Self.callbacks.withLock { $0[ObjectIdentifier(created)] = Target(pid: pid, run: run) }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .commonModes)
        for name in [
            kAXWindowCreatedNotification, kAXUIElementDestroyedNotification,
            kAXMovedNotification, kAXResizedNotification, kAXFocusedWindowChangedNotification,
            kAXWindowMiniaturizedNotification, kAXWindowDeminiaturizedNotification,
        ] {
            guard !run.retired, NativeSession.now < deadline else { subscribed = false; break }
            if AXObserverAddNotification(created, app, name as CFString, nil) != .success {
                subscribed = false
            }
        }
    }

    deinit {
        Self.callbacks.withLock { $0[ObjectIdentifier(observer)] = nil }
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }
}

// AXFocused describes a UI element. Bind AXFocusedWindow from the app
// proxy to a unique window in this enumeration, never to a child control,
// a frame or the separate NSWorkspace frontmost signal.
package enum WindowFocus {
    package static func annotate(
        pid: Int32, before: UInt64?, after: UInt64?, windows: inout [AccessWindow]
    ) {
        let matched: UInt64?
        if let before, before != 0, before == after,
           windows.count(where: { $0.pid == pid && $0.token == before }) == 1 {
            matched = before
        } else { matched = nil }
        for index in windows.indices where windows[index].pid == pid {
            windows[index].focused = matched.map { $0 == windows[index].token }
        }
    }
}

struct AccessBook {
    private var watchers: [ProcessIdentity: Watch] = [:]
    private var elements: [ProcessIdentity: [Element: UInt64]] = [:]
    private var prior: [ProcessIdentity: [Element: UInt64]] = [:]
    private var serial: UInt64 = 0
    private static let attributes = [
        kAXPositionAttribute, kAXSizeAttribute, kAXRoleAttribute, kAXSubroleAttribute,
        kAXMinimizedAttribute,
    ]

    // Keep handles only from fully enumerated applications in the current
    // sweep. Even a different set of timeouts every pass retains at most one
    // previous and one current cut, each bounded by maxWindows.
    mutating func begin(_ present: Set<ProcessIdentity>) {
        watchers = watchers.filter { present.contains($0.key) }
        prior = elements
        elements = [:]
    }

    mutating func finish() { prior = [:] }

    // A sampled row can still be useful where AX notifications are unsupported.
    // Keep this distinction visible instead of treating silence as continuity.
    func subscribed(_ id: ProcessIdentity) -> Bool { watchers[id]?.subscribed == true }

    private func boolean(_ sample: Any) -> Bool? {
        guard let number = sample as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
        return number.boolValue
    }

    private func focus(_ app: AXUIElement, pid: pid_t) -> (status: AXError, element: Element?) {
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &value)
        guard status == .success, let value, CFGetTypeID(value) == AXUIElementGetTypeID() else {
            return (status, nil)
        }
        let handle = value as! AXUIElement
        var owner: pid_t = 0
        guard AXUIElementGetPid(handle, &owner) == .success, owner == pid else { return (.invalidUIElement, nil) }
        return (.success, Element(handle: handle))
    }

    mutating func inspect(
        _ id: ProcessIdentity, run: ObservationRun, deadline: Tick, rows: inout [AccessWindow]
    ) -> AccessibilityState {
        let cutoff = min(deadline, NativeSession.now + 60_000_000)
        let app = AXUIElementCreateApplication(id.pid)
        // This sets the caller's timeout only on this proxy. Never change an
        // application attribute or the process-wide timeout.
        guard AXUIElementSetMessagingTimeout(app, 0.020) == .success else { return .unsupported }
        if watchers[id] == nil { watchers[id] = Watch(app, pid: id.pid, run: run, deadline: cutoff) }
        var next: [Element: UInt64] = [:]
        guard NativeSession.now < cutoff, !run.retired else { return .timedOut }
        let first = focus(app, pid: id.pid)
        if first.status == .apiDisabled || first.status == .cannotComplete {
            return state(first.status, deadline: cutoff)
        }
        guard NativeSession.now < cutoff, !run.retired else { return .timedOut }
        var result: CFArray?
        let maximum = min(InventoryEvidence.maxAXPerApp, InventoryEvidence.maxWindows - rows.count)
        let status = AXUIElementCopyAttributeValues(app, kAXWindowsAttribute as CFString, 0, maximum + 1, &result)
        guard status == .success, let result else { return state(status, deadline: cutoff) }
        guard CFArrayGetCount(result) <= maximum else { return .truncated }
        let list = result as NSArray
        var observed: [AccessWindow] = []
        for item in list {
            guard !run.retired, NativeSession.now < cutoff else { return .timedOut }
            guard CFGetTypeID(item as CFTypeRef) == AXUIElementGetTypeID() else { return .unsupported }
            let window = item as! AXUIElement
            var owner: pid_t = 0
            guard AXUIElementGetPid(window, &owner) == .success, owner == id.pid,
                AXUIElementSetMessagingTimeout(window, 0.020) == .success
            else { return .unavailable }
            var values: CFArray?
            let read = AXUIElementCopyMultipleAttributeValues(window, Self.attributes as CFArray, [], &values)
            guard read == .success, let values, CFArrayGetCount(values) == Self.attributes.count else {
                return state(read, deadline: cutoff)
            }
            let attributes = values as NSArray
            let key = Element(handle: window)
            let token: UInt64
            if let previous = prior[id]?[key] { token = previous }
            else { serial += 1; token = serial }
            guard next.updateValue(token, forKey: key) == nil else { return .unsupported }
            let frame = position(attributes[0], attributes[1])
            let role = classify(attributes[2] as? String, attributes[3] as? String)
            observed.append(AccessWindow(
                token: token, pid: id.pid, frame: frame, role: role,
                minimized: boolean(attributes[4])))
        }
        guard NativeSession.now < cutoff, !run.retired else { return .timedOut }
        if let handle = first.element, let before = next[handle] {
            let last = focus(app, pid: id.pid)
            if last.status == .apiDisabled || last.status == .cannotComplete {
                return state(last.status, deadline: cutoff)
            }
            guard NativeSession.now < cutoff, !run.retired else { return .timedOut }
            WindowFocus.annotate(pid: id.pid, before: before,
                                 after: last.element.flatMap { next[$0] }, windows: &observed)
        }
        elements[id] = next
        rows.append(contentsOf: observed)
        return .observed
    }

    private func state(_ error: AXError, deadline: Tick) -> AccessibilityState {
        if error == .apiDisabled { return .denied }
        if NativeSession.now >= deadline { return .timedOut }
        switch error {
        case .cannotComplete: return .unresponsive
        case .notImplemented, .attributeUnsupported: return .unsupported
        default: return .unavailable
        }
    }

    private func classify(_ role: String?, _ subrole: String?) -> ObservedRole {
        if role == kAXSheetRole { return .sheet }
        if subrole == kAXDialogSubrole || subrole == kAXSystemDialogSubrole { return .dialog }
        if role == kAXWindowRole, subrole == kAXStandardWindowSubrole { return .standard }
        return role == nil || subrole == nil ? .unknown : .other
    }

    private func position(_ origin: Any, _ extent: Any) -> PointRect? {
        guard CFGetTypeID(origin as CFTypeRef) == AXValueGetTypeID(),
            CFGetTypeID(extent as CFTypeRef) == AXValueGetTypeID()
        else { return nil }
        var point = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(origin as! AXValue, .cgPoint, &point),
            AXValueGetValue(extent as! AXValue, .cgSize, &size) else { return nil }
        return PointRect(CGRect(origin: point, size: size))
    }
}
