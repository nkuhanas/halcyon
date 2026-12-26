import ApplicationServices
import Foundation
import OwnerDesktop
import Synchronization

/// A visible normal window that belongs to no workspace, and what the app says about it.
/// Numbers and fixed words only, never a title.
package struct UnmanagedTrace: Codable, Sendable, Equatable {
    package enum Reason: String, Codable, Sendable {
        /// The app reports no window with this frame, more than one, or one it will not describe.
        case noHandle, shared, unreadable
        case fullScreen, minimized, modal, dialog, fixedFrame
        /// Nothing about the window stops the WM from taking it.
        case ordinary
    }
    package let window: UInt32
    package let pid: Int32
    package let frame: [Int]
    package let reason: Reason
    /// The app's own words for the window: role, subrole and which fixed controls it has.
    package var traits: [String]?

    package init(window: UInt32, pid: Int32, frame: [Int], reason: Reason) {
        (self.window, self.pid, self.frame, self.reason) = (window, pid, frame, reason)
    }
}

/// The longer history that does not fit the worker's 4 KB status packet.
package struct WindowTrace: Codable, Sendable, Equatable {
    package var commands: [CommandTrace] = []
    package var departed: [DepartureTrace] = []
    package var unmanaged: [UnmanagedTrace] = []
    package init() {}

    package static func url(beside homes: URL) -> URL {
        homes.deletingLastPathComponent().appendingPathComponent("halcyon-wm-v1.trace")
    }

    package static func read(_ url: URL) -> Self? {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(Self.self, from: $0) }
    }
}

/// Saves the newest trace off the placement lane. A failed write only loses diagnosis.
package final class TraceWriter: Sendable {
    private let url: URL
    private let queue = DispatchQueue(label: "halcyon.wm.trace", qos: .utility)
    private let latest = Mutex<WindowTrace?>(nil)
    package init(_ url: URL) { self.url = url }

    package func submit(_ trace: WindowTrace) {
        let idle = latest.withLock { slot in defer { slot = trace }; return slot == nil }
        guard idle else { return }
        queue.async { [self] in
            guard let trace = latest.withLock({ slot in defer { slot = nil }; return slot }),
                  let data = try? JSONEncoder().encode(trace) else { return }
            try? data.write(to: url, options: .atomic)
            chmod(url.path, 0o600)
        }
    }

    package func flush() { queue.sync {} }
}

extension NativeWindow {
    /// Constants and yes-or-no facts only. No title, value or text.
    static func traits(_ row: ServerCut.Row, _ life: Lifetime) -> [String]? {
        guard let list = try? inventory(life, checking: {}),
              let handle = list.handles.first(where: { $0.1.matches(row.frame) })?.0 else { return nil }
        var found = [kAXRoleAttribute, kAXSubroleAttribute].map { (value(handle, $0) as? String) ?? "none" }
        for name in [kAXMainAttribute, kAXFocusedAttribute, kAXModalAttribute] where value(handle, name) as? Bool == true {
            found.append(name)
        }
        for name in [kAXCloseButtonAttribute, kAXFullScreenButtonAttribute, kAXMinimizeButtonAttribute]
            where value(handle, name) != nil { found.append(name) }
        if writable(handle, kAXPositionAttribute) { found.append("movable") }
        if writable(handle, kAXSizeAttribute) { found.append("resizable") }
        found.append("children \((value(handle, kAXChildrenAttribute) as? [AnyObject])?.count ?? 0)")
        return found
    }

    static func explain(_ row: ServerCut.Row, _ life: Lifetime) -> UnmanagedTrace.Reason {
        guard let list = try? inventory(life, checking: {}) else { return .unreadable }
        let near = list.handles.filter { $0.1.matches(row.frame) }
        guard let handle = near.first?.0 else { return list.complete ? .noHandle : .unreadable }
        guard near.count == 1 else { return .shared }
        func flag(_ name: String) -> Bool { value(handle, name) as? Bool == true }
        if flag("AXFullScreen") { return .fullScreen }
        if flag(kAXMinimizedAttribute) { return .minimized }
        if flag(kAXModalAttribute) { return .modal }
        guard value(handle, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole else { return .dialog }
        return writable(handle, kAXSizeAttribute) && writable(handle, kAXPositionAttribute) ? .ordinary : .fixedFrame
    }
}

extension Executor {
    /// Asks each app once per window and frame, only when nothing else is waiting.
    func explainUnmanaged(_ server: ServerCut, _ frames: NativeFrames, sequence: UInt64) {
        let managed = Set(frames.windows.values.map(\.number))
        let rows = server.order.filter {
            $0.onScreen && $0.layer == 0 && $0.pid != getpid() && !managed.contains($0.alias)
                && $0.frame.width >= 120 && $0.frame.height >= 80 && !Screen.parked($0.frame, on: topology.screens)
        }
        var next: [UnmanagedTrace] = []
        var asked = false
        for row in rows.prefix(16) {
            let frame: [Int] = [row.frame.x, row.frame.y, row.frame.width, row.frame.height]
            let known = trace.unmanaged.first { $0.window == row.alias }
            if let old = known, old.pid == row.pid, old.frame == frame {
                next.append(old)
            } else if !asked, sequence == intent, let life = try? Lifetime(row.pid) {
                asked = true
                var entry = UnmanagedTrace(window: row.alias, pid: row.pid, frame: frame, reason: NativeWindow.explain(row, life))
                entry.traits = NativeWindow.traits(row, life)
                next.append(entry)
            }
        }
        guard next != trace.unmanaged else { return }
        trace.unmanaged = next
        traces?.submit(trace)
    }
}
