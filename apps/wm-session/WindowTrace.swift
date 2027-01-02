import AppKit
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

/// An empty backdrop the WM took off a display.
package struct SheetTrace: Codable, Sendable, Equatable {
    package let at: Int64
    package let window: UInt32
    package let pid: Int32
    package let moved: Bool
}

/// How an empty workspace got the keyboard, or that the app before it kept it.
package struct ReceiverTrace: Codable, Sendable, Equatable {
    package enum Way: String, Codable, Sendable { case request, accessibility, refused }
    package let at: Int64
    package let slot: Int
    package let way: Way

    package init(at: Int64, slot: Int, way: Way) { (self.at, self.slot, self.way) = (at, slot, way) }
}

/// What the stream in front waited on, each time that changed. No `wait` means it was picked up.
package struct StreamTrace: Codable, Sendable, Equatable {
    package let at: Int64
    package let pid: Int32
    package let wait: LaunchCounts.StreamWait?

    package init(at: Int64, pid: Int32, wait: LaunchCounts.StreamWait?) { (self.at, self.pid, self.wait) = (at, pid, wait) }
}

/// The longer history that does not fit the worker's 4 KB status packet.
package struct WindowTrace: Codable, Sendable, Equatable {
    package var commands: [CommandTrace] = []
    package var departed: [DepartureTrace] = []
    package var unmanaged: [UnmanagedTrace] = []
    package var sheets: [SheetTrace] = []
    /// Optional, so an older trace still opens.
    package var receiver: [ReceiverTrace]?
    package var stream: [StreamTrace]?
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

/// An app that leaves full screen can leave its empty backdrop behind. It fills the display, and once
/// it comes forward it hides every tile there. Nothing in it can be lost by moving it off screen.
package enum EmptySheet {
    /// `siblings` are the frames of the app's other visible windows. One that fills a display is
    /// full screen, and the backdrop is in use.
    package static func leftover(_ frame: Rect, traits: [String], siblings: [Rect], on screens: [Screen]) -> Bool {
        traits == [kAXWindowRole, kAXUnknownSubrole, "movable", "children 0"]
            && screens.contains { $0.bounds == frame }
            && !siblings.isEmpty
            && !siblings.contains { other in screens.contains { $0.bounds == other } }
    }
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
        found.append(children(handle).map { "children \($0)" } ?? "children unreadable")
        return found
    }

    /// How many parts the app says a window has. Nil when it gives no usable answer.
    static func children(_ window: AXUIElement) -> Int? {
        var count: CFIndex = 0
        switch AXUIElementGetAttributeValueCount(window, kAXChildrenAttribute as CFString, &count) {
        case .success: return count
        case .noValue: return 0
        default: return nil
        }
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
    func received(_ slot: Int, _ way: ReceiverTrace.Way) {
        let entry = ReceiverTrace(at: Int64(Date().timeIntervalSince1970 * 1000), slot: slot, way: way)
        trace.receiver = ((trace.receiver ?? []) + [entry]).suffix(32)
        traces?.submit(trace)
    }

    func waits(_ wait: LaunchCounts.StreamWait?) {
        launches.stream = wait
        guard let pid = foreground, trace.stream?.last.map({ $0.pid == pid && $0.wait == wait }) != true else { return }
        let entry = StreamTrace(at: Int64(Date().timeIntervalSince1970 * 1000), pid: pid, wait: wait)
        trace.stream = ((trace.stream ?? []) + [entry]).suffix(32)
        traces?.submit(trace)
    }

    /// Asks each app once per window and frame, only when nothing else is waiting.
    func explainUnmanaged(_ server: ServerCut, _ frames: NativeFrames, sequence: UInt64) {
        let managed = Set(frames.windows.values.map(\.number))
        let rows = server.order.filter {
            $0.onScreen && $0.layer == 0 && $0.pid != getpid() && !managed.contains($0.alias)
                && $0.frame.width >= 120 && $0.frame.height >= 80
                // A backdrop that was cleared away belongs in the corner.
                && (sheetMoves[$0.alias] == nil || !Screen.parked($0.frame, on: topology.screens))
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
        clearSheets(next, server, frames, sequence: sequence)
        guard next != trace.unmanaged else { return }
        trace.unmanaged = next
        traces?.submit(trace)
    }

    private func clearSheets(_ rows: [UnmanagedTrace], _ server: ServerCut, _ frames: NativeFrames, sequence: UInt64) {
        let now = Clock.now
        sheets = sheets.filter { entry in rows.contains { $0.window == entry.key } }
        for entry in rows {
            guard let row = server.rows[entry.window], let traits = entry.traits, sheetMoves[row.alias, default: 0] < 3,
                  let screen = topology.screens.first(where: { $0.bounds == row.frame }) else { continue }
            let siblings = server.byPID[row.pid, default: []].filter {
                $0.alias != row.alias && $0.onScreen && $0.layer == 0 && $0.frame.width >= 120 && $0.frame.height >= 80
            }
            let managed = frames.windows.values.filter { $0.life.pid == row.pid }
            guard !managed.isEmpty,
                  EmptySheet.leftover(row.frame, traits: traits, siblings: siblings.map(\.frame), on: topology.screens)
            else { continue }
            // Entering or leaving full screen passes through this state.
            let first = sheets[row.alias] ?? now
            sheets[row.alias] = first
            guard now >= first + 2 * Clock.second else { requestCut(first + 2 * Clock.second); continue }
            // Ask again now. The app must still call its own windows ordinary, so none is full screen.
            guard sequence == intent, NSEvent.pressedMouseButtons == 0, (try? frames.authorized()) != nil,
                  let life = try? Lifetime(row.pid), NativeWindow.traits(row, life) == traits,
                  managed.allSatisfy({ (try? $0.validateRaise()) != nil }),
                  // Some apps report no parts for any window. Then an empty answer proves nothing.
                  managed.allSatisfy({ (NativeWindow.children($0.element) ?? 0) > 0 }),
                  let list = try? NativeWindow.inventory(life, checking: {}),
                  let handle = list.handles.first(where: { $0.1 == row.frame })?.0,
                  let away = try? screen.park(row.frame, avoiding: topology.screens) else { continue }
            sheetMoves[row.alias, default: 0] += 1
            sheets[row.alias] = nil
            NativeWindow.moveSheet(handle, to: away)
            // The WindowServer shows the move a moment after the app accepts it.
            var moved = false
            for _ in 0..<10 where !moved {
                usleep(10_000)
                let after = try? ServerCut(single: row.alias).rows[row.alias]?.frame
                moved = after.map { Screen.parked($0, on: topology.screens) } ?? false
            }
            trace.sheets.append(SheetTrace(at: Int64(Date().timeIntervalSince1970 * 1000), window: row.alias, pid: row.pid,
                                           moved: moved))
            if trace.sheets.count > 16 { trace.sheets.removeFirst() }
            traces?.submit(trace)
        }
    }
}
