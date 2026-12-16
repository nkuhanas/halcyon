import OwnerDesktop
import Synchronization
import WindowPlanner

package struct Sample: Sendable {
    package let command: Command
    package let sequence: UInt64
    let at: UInt64
    let pointer: PointerSample?
    let focus: FocusStamp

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
    package func offer(_ command: Command, at now: UInt64, pointer: PointerSample?, focus: FocusStamp) -> Bool {
        state.withLock { state in
            if case .workspace = command {
                state.counts.received += 1
                if state.pending?.destination != nil { state.counts.coalesced += 1 }
                destination.store(intent + 1, ordering: .releasing)
            } else if state.pending != nil { return false }
            let sequence = latest.wrappingAdd(1, ordering: .acquiringAndReleasing).newValue
            state.pending = Sample(command: command, sequence: sequence, at: now, pointer: pointer, focus: focus)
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

    // Only an effect-free, absolute destination may wait for independent
    // retirement evidence. A newer selection supersedes this slot as usual.
    package func waitForObservation(_ sample: Sample, now: UInt64) {
        guard sample.destination != nil else { return }
        state.withLock { state in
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

    package func observed() { state.withLock { $0.waiting = false } }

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
