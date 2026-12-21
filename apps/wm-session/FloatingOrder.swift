import AppKit
import OwnerDesktop
import WindowPlanner

// A tile raised by a click or by its own app covers the floats of its workspace. Decide when to put
// them back. Each repair is one bounded action with its own readback of the order and the focus.
package struct FloatingOrder: Sendable {
    package struct Counts: Equatable, Codable, Sendable {
        package fileprivate(set) var submitted = 0
        package fileprivate(set) var verified = 0
        package fileprivate(set) var unconfirmed = 0
        /// Tiles that took the keyboard beneath a float, and those that had to be raised instead.
        package fileprivate(set) var quiet = 0
        package fileprivate(set) var raised = 0
    }

    package struct Cut: Sendable, Equatable {
        let page: FloatingPage
        let order: [ManagedWindow]
        let intent: UInt64
        let pinned: Int

        package init?(_ page: FloatingPage, frontToBack order: [ManagedWindow], focused: ManagedWindow,
                      intent: UInt64, elevated: Set<ManagedWindow> = []) {
            guard page.focus == focused, order.count == page.members.count, Set(order) == page.members,
                  elevated.isSubset(of: page.floats),
                  Set(order.prefix(elevated.count)) == elevated else { return nil }
            pinned = elevated.count
            self.page = page
            self.order = order
            self.intent = intent
        }
        package var settled: Bool { page.ordered(order) }
    }

    package enum Step: Equatable { case idle, wait(UInt64), raise([ManagedWindow]) }
    // The float's app is in front for a moment. Never during a double-click or typing.
    package static let pause = 300 * Clock.ms
    private var refused: (page: FloatingPage, intent: UInt64)?
    private var last: UInt64?
    private var repeats = 0
    private var misses: [ManagedWindow: Int] = [:]
    private var counts = Counts()
    package init() {}
    package var summary: Counts? { counts == Counts() ? nil : counts }

    /// `input` is when the owner last clicked or typed.
    package mutating func next(_ cut: Cut, now: UInt64, input: UInt64) -> Step {
        guard !cut.settled else { return .idle }
        if let refused, refused.page == cut.page, refused.intent == cut.intent { return .idle }
        refused = nil
        guard now >= input + Self.pause else { return .wait(input + Self.pause) }
        // An app that raises itself again with no new input would trade places with the float forever.
        repeats = last.map { input <= $0 } == true ? repeats + 1 : 0
        guard repeats < 3 else {
            refused = (cut.page, cut.intent)
            return .idle
        }
        last = now
        counts.submitted += 1
        // Backmost first keeps the owner's order of the floats. A cooperating float is already above.
        return .raise(cut.order.dropFirst(cut.pinned).filter(cut.page.floats.contains).reversed())
    }

    package mutating func finished(_ cut: Cut, verified: Bool) {
        if verified { counts.verified += 1 }
        else {
            counts.unconfirmed += 1
            refused = (cut.page, cut.intent)
        }
    }

    /// An app that ignores the quiet path three times in a row is raised from then on.
    package func quiet(_ window: ManagedWindow, in page: FloatingPage?) -> Bool {
        guard let page, page.members.contains(window), !page.floats.contains(window) else { return false }
        return misses[window, default: 0] < 3
    }
    package mutating func took(_ window: ManagedWindow, quietly: Bool) {
        if quietly { counts.quiet += 1 } else { counts.raised += 1 }
        misses[window] = quietly ? nil : misses[window, default: 0] + 1
    }
}

extension Executor {
    /// Gives a tile the keyboard beneath a visible float. False means nothing here applies or the
    /// app ignored it, and the caller raises the window as usual.
    func focusBeneathFloat(_ item: NativeWindow, in frames: NativeFrames, _ tx: Transactions,
                           sequence: UInt64) throws -> Bool {
        guard QuietFocus.available, floatOrder.quiet(item.id, in: FloatingPage(tx.desk, focusing: item.id)) else { return false }
        let sibling = front(frames).flatMap { $0.life.pid == item.life.pid ? $0.number : nil }
        let taken = try QuietFocus.take(item.life.pid, window: item.number, from: sibling)
            && verifyFocus(item, in: frames, sequence: sequence)
        // A newer owner action interrupted the readback. That says nothing about the app.
        if taken || sequence == intent { floatOrder.took(item.id, quietly: taken) }
        return taken
    }

    // Leave the system, modal panels, streams and other workspaces alone.
    // NSWindow level is not a property we own on third-party windows.
    func maintainFloatOrder(_ frames: NativeFrames, _ tx: Transactions, sequence: UInt64) throws {
        guard !tx.uncertain, departures.pending.isEmpty, !closes.affects(tx.desk.selected),
              launching == nil, arrival == nil, let page = FloatingPage(tx.desk),
              let focused = frames.windows[page.focus], !focused.isStream,
              page.floats.contains(focused.id) || floatOrder.quiet(focused.id, in: page) else { return }
        func eligible() -> Bool {
            sequence == intent && NSEvent.pressedMouseButtons == 0 && ForegroundGuard.current == .local
        }
        guard eligible(), foreground == focused.life.pid else { return }
        let ids = Dictionary(uniqueKeysWithValues: page.members.map { ($0.alias, $0) })
        func snapshot() -> FloatingOrder.Cut? {
            guard let server = try? ServerCut(visibleOnly: true) else { return nil }
            var elevated = Set<ManagedWindow>()
            let stack = server.order.compactMap { row -> ManagedWindow? in
                guard let id = ids[UInt64(row.alias)], id.process == UInt64(row.pid), row.manageable,
                      !Screen.parked(row.frame, on: tx.desk.screens) else { return nil }
                if row.workspaceFloat { elevated.insert(id) }
                return id
            }
            return FloatingOrder.Cut(page, frontToBack: stack, focused: focused.id, intent: sequence, elevated: elevated)
        }
        guard let cut = snapshot(), cut.settled || focused.ownsFocus() else { return }
        let now = Clock.now
        let events: [CGEventType] = [.keyDown, .leftMouseDown, .leftMouseUp, .rightMouseUp]
        let rest = events.map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min()!
        let input = now - min(now, UInt64(min(60, max(0, rest)) * 1e9))
        let targets: [ManagedWindow]
        switch floatOrder.next(cut, now: now, input: input) {
        case .idle: return
        case .wait(let until): requestCut(until); return
        case .raise(let floats): targets = floats
        }
        for id in targets {
            guard eligible(), let target = frames.windows[id], !target.isStream,
                  (try? target.validateRaise()) != nil else { break }
            try frames.grant.check(target)
            // An app only raises its window once it knows it is active.
            if target.life.pid != focused.life.pid, QuietFocus.available {
                guard QuietFocus.activate(target.life.pid, window: target.number) else { break }
            }
            let end = Clock.now + 120 * Clock.ms
            repeat {
                try? target.raise()
                usleep(4_000)
            } while snapshot()?.order.dropFirst(cut.pinned).first != id && Clock.now < end
        }
        // Always hand the keyboard back, even when the owner has moved on. A newer action follows it.
        // A tile that ignores the quiet path is raised. A covered float is better than lost typing.
        if !focused.ownsFocus() {
            let sibling = front(frames).flatMap { $0.life.pid == focused.life.pid ? $0.number : nil }
            let quietly = !page.floats.contains(focused.id)
                && QuietFocus.take(focused.life.pid, window: focused.number, from: sibling)
            if try !quietly || !verifyFocus(focused, in: frames, sequence: sequence) {
                try? focused.raise()
                try? focused.activate()
            }
        }
        let returned = try verifyFocus(focused, in: frames, sequence: sequence)
        floatOrder.finished(cut, verified: returned && snapshot()?.settled == true)
    }
}
