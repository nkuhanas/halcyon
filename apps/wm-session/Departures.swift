import WindowPlanner

// The process, its AX element and its CG window do not vanish atomically.
// A disappearing process is not a replacement process. Wait for convergence
// without ever transferring an old handle to a new instance.
package struct Departures {
    package enum Evidence: Equatable, Sendable {
        case settling                   // visible but incoherent
        case offstage                   // invisible, retained application may return
        case absent                     // invisible and original handle or process retired
        case reused                     // positive conflicting identity

        // A retained CG row can outlive its process. Conversely, losing
        // visibility does not prove the process or AX element has died.
        package static func classify(conflict: Bool, visible: Bool, ownerEnded: Bool, invalid: Bool,
                                     matched: Bool) -> Evidence? {
            if conflict { return .reused }
            if visible { return !ownerEnded && !invalid && matched ? nil : .settling }
            return ownerEnded || invalid ? .absent : .offstage
        }
    }
    package enum Decision: Equatable {
        case stable
        case wait(until: UInt64)
        case retire(Set<ManagedWindow>, since: UInt64)
        case suspend(Set<ManagedWindow>, retiring: Set<ManagedWindow>, since: UInt64)
    }
    private struct Track {
        let first, since: UInt64
        let evidence: Evidence
    }
    private var tracks: [ManagedWindow: Track] = [:]
    package private(set) var pending = Set<ManagedWindow>()
    package init() {}

    // Time spent protecting a stream supplies no additional evidence.
    // Keep suspects fenced until a fresh pair of cuts decides their fate.
    package mutating func pause() { tracks.removeAll() }

    // Only a continuous disagreement on the SAME visible lifetime can
    // exhaust its deadline. A hidden window keeps its home and handle.
    package mutating func inspect(_ evidence: [ManagedWindow: Evidence], now: UInt64) throws -> Decision {
        guard !evidence.values.contains(.reused) else { throw TrialError.reusedWindow }
        pending = Set(evidence.keys)
        tracks = tracks.filter { pending.contains($0.key) }
        if pending.isEmpty { return .stable }
        var first = now, next: UInt64?
        var paused = Set<ManagedWindow>()
        for (id, status) in evidence {
            let prior = tracks[id]
            let since = prior.flatMap { $0.evidence == status ? $0.since : nil } ?? now
            guard now >= (prior?.since ?? 0) else { throw TrialError.unsettledWindow }
            let start = prior?.first ?? now
            first = min(first, start)
            tracks[id] = Track(first: start, since: since, evidence: status)
            let due: UInt64
            switch status {
            case .absent: due = since + 10 * Clock.ms
            case .offstage:
                paused.insert(id)
                due = since + 90 * Clock.ms
            case .settling:
                guard now - since < 650 * Clock.ms else { throw TrialError.unsettledWindow }
                due = min(since + 650 * Clock.ms, now + (now - start < 65 * Clock.ms ? 12 : 45) * Clock.ms)
            case .reused: throw TrialError.reusedWindow
            }
            if due > now { next = min(due, next ?? due) }
        }
        if let next { return .wait(until: next) }
        if !paused.isEmpty { return .suspend(paused, retiring: pending.subtracting(paused), since: first) }
        return .retire(pending, since: first)
    }
}

// A new census is legal only before effects. It never replays the request
// that happened to observe the race.
struct WindowTransition: Error {}
