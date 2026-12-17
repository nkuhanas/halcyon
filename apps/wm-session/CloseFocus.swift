import AppKit
import DesktopCore
import OwnerDesktop
import WindowPlanner

// A passive application activation supplies evidence about foreground focus.
// When the pointer owns the selected display it cannot select the opposite
// bank. Deliberate navigation and a real pointer crossing have their own paths.
package enum CursorFocus {
    package static func ownsSelection(_ point: PointerSample?, in desk: OwnerDesk) -> Bool {
        guard let point, desk.layout.visible[point.display] == desk.layout.selected,
              let screen = desk.screens.first(where: { $0.panel.id == point.display }) else { return false }
        return screen.contains(point)
    }

    package static func accepts(_ item: ManagedWindow, in desk: OwnerDesk, pointer: PointerSample?,
                                enabled: Bool) -> Bool {
        guard enabled, desk.screens.count > 1, ownsSelection(pointer, in: desk) else { return true }
        return desk.home(item) == desk.layout.selected
    }
}

extension Screen {
    func contains(_ point: PointerSample) -> Bool {
        let factor = panel.scale
        return point.display == panel.id &&
            (bounds.x * factor ..< bounds.right * factor).contains(point.x) &&
            (bounds.y * factor ..< bounds.bottom * factor).contains(point.y)
    }
}

// A compositor can activate a different window on either display while
// its siblings are moving. Only a committed removal can nominate a target.
// The native hit and the verified final frame must agree on that target.
package struct CloseFocus: Sendable {
    package enum Step: Equatable {
        case finished, wait(UInt64), restore(ManagedWindow), receive
    }

    let display: DisplayID
    private let revision: UInt64
    private let sequence: UInt64
    private let started: UInt64
    private let scale: Int
    private let targets: [UInt64: (window: ManagedWindow, frame: Rect)]

    package init?(after desk: OwnerDesk, reflow: FrameSample?, pointer: PointerSample?,
                  sequence: UInt64, now: UInt64) {
        guard let pointer, CursorFocus.ownsSelection(pointer, in: desk),
              let reflow, reflow.sequence == desk.lastSequence,
              let screen = desk.screens.first(where: { $0.panel.id == pointer.display }),
              let tree = desk.layout.trees[desk.layout.selected],
              desk.screens.count > 1 || tree.members.count > 1 else { return nil }
        display = pointer.display
        scale = screen.panel.scale
        var visible: [UInt64: (ManagedWindow, Rect)] = [:]
        for id in tree.members where desk.layout.placed(id, in: desk.layout.selected)?.visible == true {
            guard let frame = reflow.frames[id], frame.valid else { return nil }
            visible[id.alias] = (id, frame)
        }
        targets = visible
        revision = desk.layout.version.revision
        self.sequence = sequence
        started = now
    }

    func expected(_ target: ManagedWindow) -> Rect? {
        guard let binding = targets[target.alias], binding.window == target else { return nil }
        return binding.frame
    }

    package func covers(_ target: ManagedWindow, at point: PointerSample?, now: UInt64) -> Bool {
        guard let point, point.display == display, now >= started, now - started < 300 * Clock.ms,
              let frame = expected(target) else { return false }
        return (frame.x * scale ..< frame.right * scale).contains(point.x)
            && (frame.y * scale ..< frame.bottom * scale).contains(point.y)
    }

    package func next(in desk: OwnerDesk, pointer: PointerSample?, hit: UInt64, actual: ManagedWindow?,
                      sequence current: UInt64, now: UInt64, local: Bool, buttons: Int) -> Step {
        guard current == sequence, local, buttons == 0, now >= started, now - started < 300 * Clock.ms,
              revision == desk.layout.version.revision, pointer?.display == display,
              CursorFocus.ownsSelection(pointer, in: desk) else { return .finished }
        if let actual, desk.exposed(actual) {
            if desk.selection == nil, desk.home(actual) != desk.layout.selected { return .receive }
            if let target = targets[hit]?.window,
               covers(target, at: pointer, now: now), target != actual || target != desk.selection {
                return .restore(target)
            }
        }
        // Activation can trail window retirement. A late handoff is checked
        // against fresh evidence. A menu or foreign surface is never pierced.
        for offset: UInt64 in [32, 100, 200] {
            let due = started + offset * Clock.ms
            if due > now { return .wait(due) }
        }
        return .finished
    }
}

extension Executor {
    func keepCursorFocus(_ sequence: UInt64) async throws -> Feedback? {
        guard let pending = closeFocus else { return nil }
        closeFocus = nil
        guard let tx = transactions, let frames = port, sequence == intent,
              !tx.uncertain, departures.pending.isEmpty, !closes.affects(tx.desk.selected),
              !fences.inbox.awaitingNavigation(sequence), launching == nil, arrival == nil,
              ForegroundGuard.current == .local, !frames.hasStream(in: tx.desk.selected, desk: tx.desk)
        else { return nil }

        let actual = front(frames)
        let (point, hit, token) = await MainActor.run {
            (topology.pointer(), Hover.hit(), fences.pointer.load(ordering: .acquiring))
        }
        guard sequence == intent, token == fences.pointer.load(ordering: .acquiring),
              !fences.suspended.load(ordering: .acquiring) else { return nil }
        let now = Clock.now
        switch pending.next(in: tx.desk, pointer: point, hit: hit, actual: actual?.id,
                            sequence: intent, now: now, local: ForegroundGuard.current == .local,
                            buttons: NSEvent.pressedMouseButtons) {
        case .finished:
            // A deferred ordinary focus notice can now follow the real foreground.
            if actual?.id != tx.desk.selection { requestCut(now) }
            return nil
        case .wait(let due):
            closeFocus = pending
            requestCut(due)
            return nil
        case .receive:
            guard let actual, actual.ownsFocus(), !actual.isStream else { return nil }
            return Feedback(tx, "Empty workspace", land: true, landingDisplay: pending.display)
        case .restore(let target):
            guard let actual, actual.ownsFocus(), !actual.isStream else { return nil }
            // Reuse hit, button, lifetime, permission and focus readback
            // fences. A stationary pointer needs no dwell after reflow.
            let (reply, _) = try await follow(Hover(window: target, entered: now), sequence: sequence,
                                              pointer: token, afterClose: pending)
            requestCut(Clock.now)
            return reply
        }
    }
}
