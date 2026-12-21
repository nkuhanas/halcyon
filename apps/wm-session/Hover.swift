import AppKit
import DesktopCore
import OwnerDesktop
import WindowPlanner

// The click recipient identifies a candidate, never a window lifetime.
// Keep only exposed managed handles. A menu, the rail, an untracked
// window or a parked edge cannot grant attention to the window below.
package struct HoverMap: Equatable, Sendable {
    private var targets = [UInt64: ManagedWindow]()

    package init(_ desk: OwnerDesk) {
        desk.layout.forEachPlacement { placement, _ in
            if placement.visible { targets[placement.window.alias] = placement.window }
        }
    }

    package subscript(_ hit: UInt64) -> ManagedWindow? { targets[hit] }
}

package struct Hover: Equatable, Sendable {
    package let window: ManagedWindow
    package let entered: UInt64

    package func fresh(at now: UInt64) -> Bool {
        now >= entered && now - entered < 500 * Clock.ms
    }

    package func permits(hit: UInt64, at now: UInt64, intentUnchanged: Bool,
                         pointerUnchanged: Bool, local: Bool, buttons: Int) -> Bool {
        hit == window.alias && fresh(at: now) && intentUnchanged && pointerUnchanged && local && buttons == 0
    }

    @MainActor static func hit() -> UInt64 {
        guard NSEvent.pressedMouseButtons == 0 else { return 0 }
        return FocusDecoration.hit(at: NSEvent.mouseLocation)
    }
}

// Debounce entry into a *window*. Movement inside it does not restart
// the dwell. Neither a changed layout nor an idle cursor requests focus.
package struct HoverState {
    private var entry: Hover?
    private var due: UInt64?
    private var sample: UInt64?
    private var earliest: UInt64 = 0
    package init() {}

    package var deadline: UInt64? {
        guard let due else { return sample }
        return min(due, sample ?? due)
    }

    // Coalesce hardware reports, including high-rate mice, into the
    // controller's existing one-shot. No per-event tasks or idle polling.
    package mutating func moved(at now: UInt64) {
        if sample == nil { sample = max(now, earliest) }
    }

    package var needsSample: Bool { sample != nil }
    package mutating func reset() { self = HoverState() }
    package mutating func stationary(at now: UInt64) {
        sample = nil
        earliest = now + 16 * Clock.ms
    }

    package mutating func visit(_ target: ManagedWindow?, at now: UInt64) {
        stationary(at: now)
        guard target != entry?.window else { return }
        entry = target.map { Hover(window: $0, entered: now) }
        due = target == nil ? nil : now + 32 * Clock.ms
    }

    package mutating func take(at now: UInt64, hit: UInt64) -> Hover? {
        guard let due, now >= due else { return nil }
        self.due = nil
        guard let entry, entry.window.alias == hit, entry.fresh(at: now) else {
            self.entry = nil
            return nil
        }
        return entry
    }

    // Recheck the actual hit after the keyboard focus shield ends.
    // A later entry, click, activation or command supersedes this one.
    package mutating func postpone(_ request: Hover, until deadline: UInt64) {
        guard request == entry, request.fresh(at: deadline) else { return }
        due = deadline
    }
}

package struct HoverCosts {
    package private(set) var withheld = 0
    package private(set) var alreadyFocused = 0
    package private(set) var unconfirmed = 0
    private var verified = [UInt64]()
    private var omitted = 0

    package init() {}
    package mutating func hold() { withheld += 1 }
    package mutating func current() { alreadyFocused += 1 }
    package mutating func miss() { unconfirmed += 1 }
    package mutating func confirm(_ elapsed: UInt64) {
        if verified.count < 2048 { verified.append(elapsed) }
        else { omitted += 1 }
    }

    package struct Summary: Codable, Equatable, Sendable {
        package let withheld, alreadyFocused, unconfirmed, verified, omitted: Int
        package let entryToFocusNS: Ranges?
    }
    package var summary: Summary {
        Summary(withheld: withheld, alreadyFocused: alreadyFocused, unconfirmed: unconfirmed,
                verified: verified.count, omitted: omitted, entryToFocusNS: verified.isEmpty ? nil : Ranges(verified))
    }
}

extension Executor {
    // Hover has its own admission. Discovery, a redundant foreground
    // notification or a settling workspace must not consume the gesture.
    func follow(_ hover: Hover, sequence: UInt64, pointer: UInt64,
                afterClose: CloseFocus? = nil) async throws -> (Feedback?, UInt64?) {
        let (frames, tx) = try primary()
        guard let item = frames.windows[hover.window], tx.desk.exposed(item.id),
              departures.pending.isEmpty, !closes.contains(item.id),
              ForegroundGuard.current.allowsFocus(onStream: item.isStream, workspace: false),
              hover.fresh(at: Clock.now), sequence == intent else {
            if afterClose != nil { closes.focused(verified: false, submitted: false) }
            else { hoverCosts.hold() }
            return (nil, nil)
        }
        if afterClose == nil && Clock.now < focusShieldUntil { return (nil, focusShieldUntil) }
        let before = foreground
        // Re-hit-test on the main actor *after* any slow AX validation,
        // and again between raising the window and activating its app.
        func authorize() async throws {
            let hit = await MainActor.run {
                if let afterClose, !afterClose.covers(hover.window, at: topology.pointer(), now: Clock.now) {
                    return UInt64(0)
                }
                return Hover.hit()
            }
            try frames.grant.check(item)
            guard hover.permits(hit: hit, at: Clock.now, intentUnchanged: sequence == intent,
                                pointerUnchanged: pointer == fences.pointer.load(ordering: .acquiring),
                                local: ForegroundGuard.current == .local, buttons: NSEvent.pressedMouseButtons),
                  foreground == before || foreground == item.life.pid else { throw WMFailure.focusChanged }
        }
        if item.ownsFocus() {
            if afterClose != nil {
                // The compositor already chose the correct window. Recheck
                // the hit and only synchronize our selection, never raise.
                do { try await authorize() }
                catch is WMFailure { return (nil, nil) }
            } else { hoverCosts.current() }
        } else {
            var dispatched = false
            do {
                try item.validateRaise(expected: afterClose?.expected(item.id))
                try await authorize()
                dispatched = true
                if try !focusBeneathFloat(item, in: frames, tx, sequence: sequence) {
                    try await authorize()
                    try item.raise()
                    if !item.active {
                        try await authorize()
                        try item.activate()
                    }
                }
                guard try verifyFocus(item, in: frames, sequence: sequence) else { throw WMFailure.noReadback }
                let now = Clock.now
                if afterClose != nil { closes.focused(verified: true, submitted: true) }
                else { hoverCosts.confirm(now - hover.entered) }
                focusShieldUntil = 0
            } catch is WMFailure {
                if afterClose != nil { closes.focused(verified: false, submitted: dispatched) }
                else if dispatched { hoverCosts.miss() } else { hoverCosts.hold() }
                return (nil, nil)
            }
        }
        guard tx.desk.selection != item.id else { return (nil, nil) }
        guard try tx.notice(item.id, current: { sequence == intent }) else { return (nil, nil) }
        return (Feedback(tx, "Workspace \(tx.desk.selected)"), nil)
    }
}
