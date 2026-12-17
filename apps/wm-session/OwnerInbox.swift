import OwnerDesktop
import Synchronization
import WindowPlanner

package struct Sample: Sendable {
    package let command: Command
    package let sequence: UInt64
    let at: UInt64
    let pointer: PointerSample?
    package let focus: FocusStamp
    let home: Int?
    let revision: UInt64?

    var localLaunch: Bool {
        switch command {
        case .launch(.ghostty), .launch(.yazi): home != nil
        default: false
        }
    }

    func fresh(at now: UInt64) -> Bool { now >= at && now - at < 700 * Clock.ms }

    // A user launch addresses a slot. It can survive the observed retirement
    // of its last window, but can never transfer attention to another app.
    package func mayLaunch(in desk: OwnerDesk, focused: ManagedWindow?, activation: UInt64,
                           localReceiver: Bool, latest: UInt64, now: UInt64,
                           streamReserved: Bool) -> Bool {
        guard case .launch = command, home == desk.selected, sequence == latest,
              fresh(at: now), !streamReserved else { return false }
        if focus.permits(command, focused: focused, activation: activation) { return true }
        guard localLaunch else { return false }
        // The empty receiver can finish activating between the key and
        // dispatch. It is local to this WM, never another application.
        if desk.selection == nil && localReceiver && focused == nil { return true }
        guard activation == focus.activation else { return false }
        if let focused, desk.home(focused) == Slot.id(desk.selected), desk.exposed(focused) {
            // The exact foreground lifetime is already on the addressed
            // slot. A delayed focus notice need not veto a local launch.
            return true
        }
        guard desk.selection == nil, focus.selected.map({ desk.home($0) == nil }) ?? true else { return false }
        guard let focused else { return true }
        return desk.home(focused) != nil && !desk.exposed(focused)
    }

    package var destination: Int? {
        if case .workspace(let n) = command { return n }
        return nil
    }
}

// The Cocoa thread offers and consumes work. Absolute selections replace
// each other. A send is a separate edit to the original focused lifetime,
// so retain at most one in front of the latest selection. Neither key can
// lend its focus stamp or attention to the other.
package final class OwnerInbox: Sendable {
    package struct Counts: Codable, Equatable, Sendable {
        package fileprivate(set) var received = 0
        package fileprivate(set) var coalesced = 0
        package fileprivate(set) var superseded = 0
        package fileprivate(set) var verified = 0
        // Optional fields keep previous receipts decodable. Unchanged
        // is separate from verified transactions and never a frame write.
        package fileprivate(set) var unchanged: Int?
        package fileprivate(set) var fromStream: Int?
        package fileprivate(set) var cursorMatched: Int?
        package fileprivate(set) var cursorUnconfirmed: Int?
        package fileprivate(set) var cursorWithheld: Int?
        package fileprivate(set) var deferred = 0
        package fileprivate(set) var withheld = 0
    }

    // Totals for launch commands at the local handler. Defer counts are
    // repeated waits, never extra requests or proof of a process starting.
    package struct LaunchInput: Codable, Equatable, Sendable {
        package fileprivate(set) var received = 0
        package fileprivate(set) var busy = 0
        package fileprivate(set) var deferred = 0
        package fileprivate(set) var displaced = 0
        package fileprivate(set) var expired = 0
    }

    package enum Publication: Sendable { case suppress, railOnly, normal }

    private struct State {
        var launches = LaunchInput()
        var transfer: Sample?
        var lastEdit: UInt64?
        var pending: Sample?
        var waiting = false
        var counts = Counts()
    }
    private let state = Mutex(State())
    private let latest = Atomic<UInt64>(0)
    private let destination = Atomic<UInt64>(0)

    package init() {}
    package var intent: UInt64 { latest.load(ordering: .acquiring) }
    package var counts: Counts { state.withLock { $0.counts } }
    package var launchInput: LaunchInput? { state.withLock { $0.launches.received == 0 ? nil : $0.launches } }
    package var ready: Bool { state.withLock { $0.transfer != nil || ($0.pending != nil && !$0.waiting) } }
    package var waiting: Bool { state.withLock { $0.waiting } }

    package func awaitingNavigation(_ sequence: UInt64) -> Bool {
        state.withLock { $0.waiting && $0.pending?.sequence == sequence && $0.pending?.destination != nil }
    }

    package func current(_ sequence: UInt64) -> Bool {
        sequence >= destination.load(ordering: .acquiring)
    }

    // Only an uninterrupted run of selection keys may follow a move.
    // A clear, a different edit or expiry invalidates the original request.
    // This exemption never applies to focus, the rail, or a pointer transfer.
    package func permitsEdit(_ sample: Sample, at now: UInt64) -> Bool {
        guard sample.fresh(at: now) else { return false }
        guard case .send = sample.command else { return sample.sequence == intent }
        return state.withLock { state in
            state.lastEdit == sample.sequence &&
                (sample.sequence == intent || state.pending?.destination != nil)
        }
    }

    @discardableResult
    package func offer(_ command: Command, at now: UInt64, pointer: PointerSample?, focus: FocusStamp,
                       home: Int? = nil, revision: UInt64? = nil, foreground: ForegroundGuard = .local) -> Bool {
        guard foreground.allows(command) else { return false }
        return state.withLock { state in
            if case .launch = command {
                state.launches.received += 1
                if state.pending != nil || state.transfer != nil { state.launches.busy += 1 }
            }
            if case .workspace = command {
                state.counts.received += 1
                if foreground == .stream {
                    state.counts.fromStream = (state.counts.fromStream ?? 0) + 1
                }
                if case .launch = state.pending?.command { state.launches.displaced += 1 }
                if state.pending?.destination != nil { state.counts.coalesced += 1 }
                destination.store(intent + 1, ordering: .releasing)
            } else if state.pending != nil || state.transfer != nil { return false }
            let sequence = latest.wrappingAdd(1, ordering: .acquiringAndReleasing).newValue
            // A rail selection can predate a stream taking focus. Even
            // selecting the same local workspace must return the keyboard.
            let sample = Sample(command: command, sequence: sequence, at: now, pointer: pointer,
                                focus: focus, home: home, revision: foreground == .local ? revision : nil)
            if sample.destination == nil { state.lastEdit = sequence }
            if case .send = command { state.transfer = sample }
            else { state.pending = sample }
            state.waiting = false
            return true
        }
    }

    package func take() -> Sample? {
        state.withLock { state in
            if let move = state.transfer {
                state.transfer = nil
                return move
            }
            guard !state.waiting else { return nil }
            defer { state.pending = nil }
            return state.pending
        }
    }

    // Only pre-dispatch work can wait. Reuse the same pending slot for a
    // close-adjacent terminal launch. Never replay a submitted operation.
    package func waitForObservation(_ sample: Sample, now: UInt64) {
        guard sample.destination != nil || sample.localLaunch else { return }
        state.withLock { state in
            if sample.localLaunch {
                guard sample.sequence == intent, state.pending == nil else {
                    state.launches.displaced += 1
                    return
                }
                guard sample.fresh(at: now) else {
                    state.launches.expired += 1
                    return
                }
                state.launches.deferred += 1
                state.pending = sample
                state.waiting = true
                return
            }
            guard sample.sequence == intent, state.pending == nil else {
                state.counts.superseded += 1
                return
            }
            guard now < sample.at + 1_200 * Clock.ms else {
                state.counts.withheld += 1
                return
            }
            state.pending = sample
            state.waiting = true
            state.counts.deferred += 1
        }
    }

    // A waiting navigation suppresses the old page. A launch waits ON
    // the current page: publish its newly empty tree and let the local
    // receiver protect it only while the original attention is still valid.
    package func observed(sequence: UInt64, slot: Int?, activation: UInt64,
                          now: UInt64, ready: Bool, launchReady: Bool = true) -> Publication {
        state.withLock { state in
            guard current(sequence) else { return .suppress }
            guard state.waiting, let pending = state.pending else { return .normal }
            guard pending.sequence == sequence else { return .suppress }
            if pending.destination != nil {
                if now >= pending.at + 1_200 * Clock.ms {
                    state.counts.withheld += 1
                    state.pending = nil
                    state.waiting = false
                } else if ready { state.waiting = false }
                return .suppress
            }
            if ready && launchReady { state.waiting = false }
            guard pending.fresh(at: now) else {
                state.launches.expired += 1
                state.pending = nil
                state.waiting = false
                return .railOnly
            }
            guard ready, launchReady, pending.home == slot,
                  pending.focus.activation == activation else { return .railOnly }
            return .normal
        }
    }

    package func finish(_ sample: Sample, verified: Bool, unchanged: Bool = false,
                        cursor: WorkspaceCursor.Result? = nil) {
        guard sample.destination != nil else { return }
        state.withLock { state in
            if verified { state.counts.verified += 1 }
            else if !current(sample.sequence) { state.counts.superseded += 1 }
            else if unchanged { state.counts.unchanged = (state.counts.unchanged ?? 0) + 1 }
            else { state.counts.withheld += 1 }
            switch cursor {
            case .matched: state.counts.cursorMatched = (state.counts.cursorMatched ?? 0) + 1
            case .unconfirmed: state.counts.cursorUnconfirmed = (state.counts.cursorUnconfirmed ?? 0) + 1
            case .withheld: state.counts.cursorWithheld = (state.counts.cursorWithheld ?? 0) + 1
            case nil: break
            }
        }
    }

    package func clear() {
        state.withLock { state in
            if state.pending?.destination != nil { state.counts.withheld += 1 }
            state.transfer = nil
            state.lastEdit = nil
            state.pending = nil
            state.waiting = false
            destination.store(latest.wrappingAdd(1, ordering: .acquiringAndReleasing).newValue, ordering: .releasing)
        }
    }
}
