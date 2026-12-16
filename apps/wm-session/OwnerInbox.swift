import OwnerDesktop
import Synchronization
import WindowPlanner

package struct Sample: Sendable {
    package let command: Command
    package let sequence: UInt64
    let at: UInt64
    let pointer: PointerSample?
    let focus: FocusStamp
    let home: Int?

    var localLaunch: Bool {
        switch command {
        case .launch(.ghostty), .launch(.yazi): home != nil
        default: false
        }
    }

    // A user launch addresses a slot. It can survive the observed retirement
    // of its last window, but can never transfer attention to another app.
    package func mayLaunch(in desk: OwnerDesk, focused: ManagedWindow?, activation: UInt64,
                           localReceiver: Bool, latest: UInt64, now: UInt64) -> Bool {
        guard case .launch = command, home == desk.selected, sequence == latest,
              now >= at, now - at < 700 * Clock.ms else { return false }
        if focus.permits(command, focused: focused, activation: activation) { return true }
        guard localLaunch, let previous = focus.selected, desk.home(previous) == nil,
              desk.selection == nil else { return false }
        if localReceiver && focused == nil { return true }
        guard let focused else { return activation == focus.activation }
        return desk.home(focused) != nil && !desk.exposed(focused) && activation == focus.activation
    }

    package var destination: Int? {
        if case .workspace(let n) = command { return n }
        return nil
    }
}

// The Cocoa thread alone offers and consumes the single pending slot.
// The AX lane reads the sequence without waiting for the main actor. An
// absolute selection can overtake older work. Relative actions never inherit
// another window's focus stamp, and are never coalesced into a different edit.
package final class OwnerInbox: Sendable {
    package struct Counts: Codable, Equatable, Sendable {
        package fileprivate(set) var received = 0
        package fileprivate(set) var coalesced = 0
        package fileprivate(set) var superseded = 0
        package fileprivate(set) var verified = 0
        package fileprivate(set) var deferred = 0
        package fileprivate(set) var withheld = 0
    }

    private struct State {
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
    package var ready: Bool { state.withLock { $0.pending != nil && !$0.waiting } }
    package var waiting: Bool { state.withLock { $0.waiting } }

    package func current(_ sequence: UInt64) -> Bool {
        sequence >= destination.load(ordering: .acquiring)
    }

    @discardableResult
    package func offer(_ command: Command, at now: UInt64, pointer: PointerSample?, focus: FocusStamp,
                       home: Int? = nil) -> Bool {
        state.withLock { state in
            if case .workspace = command {
                state.counts.received += 1
                if state.pending?.destination != nil { state.counts.coalesced += 1 }
                destination.store(intent + 1, ordering: .releasing)
            } else if state.pending != nil { return false }
            let sequence = latest.wrappingAdd(1, ordering: .acquiringAndReleasing).newValue
            state.pending = Sample(command: command, sequence: sequence, at: now, pointer: pointer, focus: focus, home: home)
            state.waiting = false
            return true
        }
    }

    package func take() -> Sample? {
        state.withLock { state in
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
                guard sample.sequence == intent, state.pending == nil, now >= sample.at,
                      now - sample.at < 700 * Clock.ms else { return }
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

    package func observed(ready: Bool = true) {
        guard ready else { return }
        state.withLock { $0.waiting = false }
    }

    package func finish(_ sample: Sample, verified: Bool) {
        guard sample.destination != nil else { return }
        state.withLock { state in
            if verified { state.counts.verified += 1 }
            else if !current(sample.sequence) { state.counts.superseded += 1 }
            else { state.counts.withheld += 1 }
        }
    }

    package func clear() {
        state.withLock { state in
            if state.pending?.destination != nil { state.counts.withheld += 1 }
            state.pending = nil
            state.waiting = false
            destination.store(latest.wrappingAdd(1, ordering: .acquiringAndReleasing).newValue, ordering: .releasing)
        }
    }
}
