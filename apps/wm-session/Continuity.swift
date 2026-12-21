import OwnerDesktop
import WindowPlanner

// A successful button press only means that we sent a close. A missing
// reply is common when the application is already exiting. Neither is
// evidence of removal. These probes cannot issue effects or retire handles.
package struct CloseWatch {
    package struct Counts: Codable, Sendable, Equatable {
        package fileprivate(set) var sent = 0
        package fileprivate(set) var noReply = 0
        package fileprivate(set) var removed = 0
        package fileprivate(set) var hidden = 0
        package fileprivate(set) var unresolved = 0
        package fileprivate(set) var pending = 0
        package fileprivate(set) var focusReturned: Int?
        package fileprivate(set) var focusWithheld: Int?
        package fileprivate(set) var focusUnconfirmed: Int?
    }

    private struct Request {
        let slot: Int
        let sequence: UInt64?
        var probe = WindowProbe()
    }
    private var requests: [ManagedWindow: Request] = [:]
    package private(set) var counts = Counts()
    package init() {}

    package func contains(_ id: ManagedWindow) -> Bool { requests[id] != nil }
    package func affects(_ slot: Int) -> Bool { requests.values.contains { $0.slot == slot } }

    package func superseded(_ id: ManagedWindow, by sequence: UInt64) -> Bool {
        requests[id]?.sequence.map { $0 != sequence } ?? false
    }

    package mutating func focused(verified: Bool, submitted: Bool) {
        if verified { counts.focusReturned = (counts.focusReturned ?? 0) + 1 }
        else if submitted { counts.focusUnconfirmed = (counts.focusUnconfirmed ?? 0) + 1 }
        else { counts.focusWithheld = (counts.focusWithheld ?? 0) + 1 }
    }

    // Bounded by admitted windows. Only an explicit new intent can send
    // another press once this request finishes or the probe budget runs out.
    package mutating func sent(_ id: ManagedWindow, in slot: Int, reply: Bool, now: UInt64,
                               sequence: UInt64? = nil) {
        guard requests[id] == nil else { return }
        var request = Request(slot: slot, sequence: sequence)
        request.probe.restart(at: now)
        requests[id] = request
        counts.sent += 1
        if !reply { counts.noReply += 1 }
        counts.pending = requests.count
    }

    package mutating func departed(_ id: ManagedWindow, hidden: Bool) {
        guard requests.removeValue(forKey: id) != nil else { return }
        if hidden { counts.hidden += 1 } else { counts.removed += 1 }
        counts.pending = requests.count
    }

    package mutating func next(after now: UInt64) -> UInt64? {
        var soonest: UInt64?
        for (id, request) in requests {
            if let due = request.probe.next(after: now) {
                soonest = min(soonest ?? due, due)
            } else {
                requests[id] = nil
                counts.unresolved += 1
            }
        }
        counts.pending = requests.count
        return soonest
    }

    mutating func finish() {
        counts.unresolved += requests.count
        requests.removeAll()
        counts.pending = 0
    }
}

package struct Refusals: Codable, Sendable, Equatable {
    package private(set) var count = 0
    package private(set) var last: TrialError?
    package init() {}

    // Uncertain platform writes, a replaced identity or a broken lease
    // require a fresh native census. Never continue with that frame ledger.
    package mutating func contain(_ issue: TrialError, uncertain: Bool) -> Bool {
        guard !uncertain else { return false }
        switch issue {
        case .noTarget, .focusChanged, .changedFrame, .inventory, .parking, .refused, .unsupported,
             .readback, .capacity, .writeRefused, .unsettledWindow, .unverified,
             .sizeMismatch, .originMismatch, .frameMismatch, .writeTimeout, .parkMismatch, .streamMismatch:
            count += 1
            last = issue
            return true
        default:
            return false
        }
    }
}

extension Executor {
    func contain(_ issue: TrialError) -> Bool {
        guard let transactions else { return false }
        return refusals.contain(issue, uncertain: transactions.uncertain)
    }
}
// launchd starts the installed app once at login. Hold the same app open
// through preflight failures, wake, topology changes and fenced workers.
// An actual crash is terminal. Only the owner starts a new app then.
package struct ResidentLifecycle {
    package private(set) var rebinds = 0
    /// The last active worker stopped halfway through its own move, and the next one finishes it.
    package private(set) var unfinished = false
    private var finishedAt: UInt64?
    private var delayMS: UInt64 = 250
    package init() {}

    // At most once in 30 seconds, so a move that is always interrupted cannot repeat by itself.
    package mutating func left(halfway: Bool, at now: UInt64) {
        unfinished = halfway && (finishedAt.map { now >= $0 + 30 * Clock.second } ?? true)
        if unfinished { finishedAt = now }
    }

    package mutating func next(_ issue: TrialError, wasActive: Bool) -> UInt64? {
        guard issue != .writerCrash else { return nil }
        if wasActive { delayMS = 250 }
        rebinds += 1
        // The guardian starts again as the button or password entry ends. Do not lengthen the wait as well.
        if issue == .heldInput || issue == .secureEntry { return 50 * Clock.ms }
        defer { delayMS = min(8_000, delayMS * 2) }
        return delayMS * Clock.ms
    }
}
