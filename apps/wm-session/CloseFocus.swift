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

// The compositor may activate another display before or after reflow. A
// confirmed removal opens one short opportunity to return focus to a local
// survivor. Never poll continuously or reissue a submitted focus change.
package struct CloseFocus: Sendable {
    package enum Step: Equatable {
        case finished, wait(UInt64), restore(ManagedWindow), receive
    }

    let display: DisplayID
    private let revision: UInt64
    private let sequence: UInt64
    private let started: UInt64

    package init?(after desk: OwnerDesk, pointer: PointerSample?, sequence: UInt64, now: UInt64) {
        guard desk.screens.count > 1, let pointer,
              CursorFocus.ownsSelection(pointer, in: desk) else { return nil }
        display = pointer.display
        revision = desk.layout.version.revision
        self.sequence = sequence
        started = now
    }

    package func next(in desk: OwnerDesk, pointer: PointerSample?, hit: UInt64, actual: ManagedWindow?,
                      sequence current: UInt64, now: UInt64, local: Bool, buttons: Int) -> Step {
        guard current == sequence, local, buttons == 0, now >= started, now - started < 300 * Clock.ms,
              revision == desk.layout.version.revision, pointer?.display == display,
              CursorFocus.ownsSelection(pointer, in: desk) else { return .finished }
        if let actual, desk.exposed(actual), desk.home(actual) != desk.layout.selected {
            if desk.selection == nil { return .receive }
            if let target = HoverMap(desk)[hit], desk.home(target) == desk.layout.selected {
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
        case .finished: return nil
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
                                              pointer: token, afterClose: pending.display)
            requestCut(Clock.now)
            return reply
        }
    }
}
