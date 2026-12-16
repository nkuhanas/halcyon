import WindowPlanner

// The process, its AX element and its CG window do not vanish atomically.
// A disappearing process is not a replacement process. Wait for convergence
// without ever transferring an old handle to a new instance.
package struct Departures {
    package enum Evidence: Equatable, Sendable {
        case settling                   // still visible in one source
        case absent                     // CG gone and original handle or process retired
        case reused                     // positive conflicting identity
    }
    package enum Decision: Equatable {
        case stable
        case wait(until: UInt64)
        case retire(Set<ManagedWindow>, since: UInt64)
    }
    package private(set) var pending = Set<ManagedWindow>()
    private var confirmedSince: [ManagedWindow: UInt64] = [:]
    private var started: UInt64?
    package init() {}

    // One call per independent cut. No deletion on an AX error, a single
    // missing row, a hidden app, minimization, or an elapsed timer alone.
    package mutating func inspect(_ evidence: [ManagedWindow: Evidence], now: UInt64) throws -> Decision {
        guard !evidence.values.contains(.reused) else { throw TrialError.reusedWindow }
        pending = Set(evidence.keys)
        if pending.isEmpty {
            started = nil
            confirmedSince.removeAll(keepingCapacity: true)
            return .stable
        }
        let first = started ?? now
        started = first
        guard now >= first, now - first < 650 * Clock.ms else { throw TrialError.unsettledWindow }
        confirmedSince = confirmedSince.filter { evidence[$0.key] == .absent }
        var next: UInt64?
        for (id, status) in evidence {
            let due: UInt64
            if status == .absent {
                let seen = confirmedSince[id] ?? now
                confirmedSince[id] = seen
                due = seen + 10 * Clock.ms
            } else {
                due = now + (now - first < 65 * Clock.ms ? 12 : 45) * Clock.ms
            }
            if due > now { next = min(due, next ?? due) }
        }
        if let next { return .wait(until: min(next, first + 650 * Clock.ms)) }
        return .retire(pending, since: first)
    }
}

// A new census is legal only before effects. It never replays the request
// that happened to observe the race.
struct WindowTransition: Error {}
