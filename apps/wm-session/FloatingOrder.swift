import AppKit
import OwnerDesktop
import WindowPlanner

// At most one order-only message per observation. A new observation must
// prove both the next stack and the original focus before continuing.
package struct FloatingOrder: Sendable {
    package struct Counts: Equatable, Codable, Sendable {
        package fileprivate(set) var submitted = 0
        package fileprivate(set) var verified = 0
        package fileprivate(set) var unconfirmed = 0
    }

    package struct Cut: Sendable, Equatable {
        let page: FloatingPage
        let order: [ManagedWindow]
        let activation, intent: UInt64
        let pinned: Int

        package init?(_ page: FloatingPage, frontToBack order: [ManagedWindow], focused: ManagedWindow,
                      activation: UInt64, intent: UInt64, elevated: Set<ManagedWindow> = []) {
            guard page.focus == focused, order.count == page.members.count, Set(order) == page.members,
                  elevated.isSubset(of: page.floats),
                  Set(order.prefix(elevated.count)) == elevated else { return nil }
            pinned = elevated.count
            self.page = page
            self.order = order
            self.activation = activation
            self.intent = intent
        }
    }

    package enum Step: Equatable { case idle, observe, raise(ManagedWindow) }
    private var sent: Cut?
    private var remaining: [ManagedWindow] = []
    private var expected: [ManagedWindow] = []
    private var deadline: UInt64 = 0
    private var blocked: Cut?
    private var counts = Counts()
    package init() {}
    package var summary: Counts? { counts.submitted == 0 ? nil : counts }
    var checking: Bool { sent != nil }

    package mutating func interrupt() {
        if sent != nil { counts.unconfirmed += 1 }
        sent = nil
        remaining.removeAll()
        expected.removeAll()
        blocked = nil
    }

    // A returned candidate is just a proposal until submitted(). Manual
    // restacking, a new owner input or a different lifetime cancels it.
    package mutating func next(_ cut: Cut, now: UInt64) -> Step {
        if let sent {
            guard sent.page == cut.page, sent.activation == cut.activation, sent.intent == cut.intent,
                  sent.pinned == cut.pinned else {
                interrupt()
                return .observe
            }
            if cut == sent && now < deadline { return .observe }
            guard cut.order == expected else {
                interrupt()
                blocked = cut
                return .idle
            }
            counts.verified += 1
            self.sent = nil
            if remaining.isEmpty { return .idle }
        } else {
            guard blocked != cut else { return .idle }
            blocked = nil
            guard !cut.page.ordered(cut.order) else { return .idle }
            // A cooperative float is already above the entire normal
            // stack. AXRaise on another app cannot cross that boundary.
            remaining = cut.order.dropFirst(cut.pinned).filter { cut.page.floats.contains($0) }
        }
        guard let target = remaining.last else { return .idle }
        return .raise(target)
    }

    package mutating func submitted(_ target: ManagedWindow, from cut: Cut, now: UInt64) {
        precondition(sent == nil && remaining.last == target && cut.page.floats.contains(target))
        remaining.removeLast()
        expected = Array(cut.order.prefix(cut.pinned)) + [target]
        expected += cut.order.dropFirst(cut.pinned).filter { $0 != target }
        sent = cut
        deadline = now + 100 * Clock.ms
        counts.submitted += 1
    }
}

extension Executor {
    // Leave the system, modal panels, streams and other workspaces alone.
    // NSWindow level is not a property we own on third-party windows.
    func maintainFloatOrder(_ frames: NativeFrames, _ tx: Transactions, sequence: UInt64) throws {
        guard order.resident, !tx.uncertain, departures.pending.isEmpty, !closes.affects(tx.desk.selected),
              launching == nil, arrival == nil, let page = FloatingPage(tx.desk),
              let focused = frames.windows[page.focus], !focused.isStream else {
            floatOrder.interrupt()
            return
        }
        let generation = activation
        func eligible() -> Bool {
            sequence == intent && generation == activation && NSEvent.pressedMouseButtons == 0
                && ForegroundGuard.current == .local && foreground == focused.life.pid
        }
        guard eligible() else { floatOrder.interrupt(); return }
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
            return FloatingOrder.Cut(page, frontToBack: stack, focused: focused.id,
                                     activation: generation, intent: sequence, elevated: elevated)
        }
        guard let cut = snapshot() else { floatOrder.interrupt(); return }
        if (floatOrder.checking || !page.ordered(cut.order)) && !focused.ownsFocus() {
            floatOrder.interrupt()
            return
        }
        switch floatOrder.next(cut, now: Clock.now) {
        case .idle: return
        case .observe: break
        case .raise(let id):
            guard let target = frames.windows[id], !target.isStream, eligible(),
                  (try? target.validateRaise()) != nil, focused.ownsFocus(),
                  snapshot() == cut else { floatOrder.interrupt(); return }
            try frames.grant.check(target)
            guard eligible() else { floatOrder.interrupt(); return }
            floatOrder.submitted(id, from: cut, now: Clock.now)
            // No activation, key-window assignment or synthetic input.
            // A missing AX reply still goes through independent readback.
            try? target.raise()
        }
        requestCut(Clock.now + 12 * Clock.ms)
    }
}
