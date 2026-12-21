import Darwin
import OwnerDesktop
import WindowPlanner

/// What a failed placement asked for and what the window did instead. For status only.
package struct Dispute: Codable, Equatable, Sendable {
    package let issue: TrialError
    package let before, asked: Rect
    package internal(set) var seen: [Rect] = []
}

package struct HeldTrace: Codable, Equatable, Sendable {
    package let pid: pid_t
    package let dispute: Dispute?
    /// The window gets one more try once it settles.
    package let retry: Bool
}

// Negative evidence only. A new controller cannot see an uncommitted
// newcomer in the last good layout. Without this fence it could interpret
// the same foreground window as another arrival and repeat a failed write.
// Scoped to one login guardian. Never a home or permission to issue work.
package struct AdmissionHolds: Codable, Equatable, Sendable {
    private struct Key: Codable, Equatable, Sendable {
        let number: UInt32
        let pid: pid_t
        let birth: UInt64
        var missing = false
        var dispute: Dispute?
        // An app that is still opening can move its own window after a
        // placement. One more try is allowed once the window keeps still.
        var retry = false, ready = false
        var still: Rect?
        var since: UInt64 = 0

        init?(_ window: ManagedWindow) {
            guard let number = UInt32(exactly: window.alias), number > 0,
                  let pid = pid_t(exactly: window.process), pid > 1, window.birth > 0 else { return nil }
            self.number = number
            self.pid = pid
            birth = window.birth
        }
    }

    private let guardian: pid_t
    private let birth: UInt64
    private var keys: [Key] = []

    package init(guardian: pid_t, birth: UInt64) {
        self.guardian = guardian
        self.birth = birth
    }

    package var count: Int { keys.count }
    /// For status only. The full keys stay in the private checkpoint.
    package var traces: [HeldTrace] { keys.map { HeldTrace(pid: $0.pid, dispute: $0.dispute, retry: $0.retry) } }
    var valid: Bool {
        guardian > 1 && birth > 0 && count <= OwnerDesk.limit
            && Set(keys.map(\.number)).count == count
            && keys.allSatisfy { $0.number > 0 && $0.pid > 1 && $0.birth > 0 }
    }

    package func belongs(to pid: pid_t, birth: UInt64) -> Bool {
        guardian == pid && self.birth == birth
    }

    // Require two missing censuses or a new owner. A merely hidden
    // surface still has a row and a single gap can be transient.
    package mutating func reconcile(now: UInt64, row: (UInt32) -> (pid: pid_t, frame: Rect)?) {
        keys.removeAll { key in
            if let current = row(key.number) { return current.pid != key.pid }
            return key.missing
        }
        for index in keys.indices {
            let frame = row(keys[index].number)?.frame
            keys[index].missing = frame == nil
            if frame == nil || frame != keys[index].still {
                (keys[index].still, keys[index].since, keys[index].ready) = (frame, now, false)
            } else if keys[index].retry, now >= keys[index].since + Self.rest {
                keys[index].ready = true
            }
        }
    }

    private static let rest = 2 * Clock.second
    private var waiting: [Key] { keys.filter { $0.retry && !$0.ready } }
    /// Before its second try a window gets no Accessibility work at all.
    package func resting(_ number: UInt32) -> Bool { waiting.contains { $0.number == number } }
    package var next: UInt64? { waiting.map { $0.since + Self.rest }.min() }

    package mutating func admits(_ window: ManagedWindow) -> Bool {
        guard let key = Key(window) else { return false }
        if let index = keys.firstIndex(where: { $0.number == key.number }) {
            if keys[index].pid == key.pid && keys[index].birth == key.birth { return keys[index].ready }
            keys.remove(at: index)
        }
        // Reserve room before automatic work, never evict a live hold.
        return count < OwnerDesk.limit
    }

    fileprivate mutating func release(_ window: ManagedWindow) { keys.removeAll { UInt64($0.number) == window.alias } }

    mutating func hold(_ window: ManagedWindow, _ dispute: Dispute? = nil, retry: Bool = false) {
        guard admits(window), var key = Key(window) else { return }
        key.dispute = dispute
        if let index = keys.firstIndex(where: { $0.number == key.number }) {
            // The second try failed too.
            keys[index] = key
        } else {
            key.retry = retry
            keys.append(key)
        }
    }
}

extension Transactions {
    // Reserve space for a hold before any effect. Only an arrival that
    // escaped settlement can reach the next worker's negative filter.
    package func discovered(_ window: ManagedWindow, slot: Int, hint: Placement, floating: Bool,
                            holds: inout AdmissionHolds) throws -> Outcome {
        guard !uncertain, desk.home(window) == nil, holds.admits(window) else { throw TrialError.refused }
        defer {
            if desk.home(window) != nil { holds.release(window) }
            else if uncertain { holds.hold(window, dispute, retry: true) }
        }
        if floating { return try apply(.arrived(window, slot, hint, floating: true)) }
        return try placeArrival(window, slot: slot, hint: hint)
    }
}
