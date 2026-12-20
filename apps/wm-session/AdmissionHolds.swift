import Darwin
import OwnerDesktop
import WindowPlanner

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
    package var processes: [pid_t] { keys.map(\.pid) }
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
    package mutating func reconcile(owner: (UInt32) -> pid_t?) {
        keys.removeAll { key in
            if let current = owner(key.number) { return current != key.pid }
            return key.missing
        }
        for index in keys.indices {
            keys[index].missing = owner(keys[index].number) == nil
        }
    }

    package mutating func admits(_ window: ManagedWindow) -> Bool {
        guard let key = Key(window) else { return false }
        if let index = keys.firstIndex(where: { $0.number == key.number }) {
            if keys[index].pid == key.pid && keys[index].birth == key.birth { return false }
            keys.remove(at: index)
        }
        // Reserve room before automatic work, never evict a live hold.
        return count < OwnerDesk.limit
    }

    mutating func hold(_ window: ManagedWindow) {
        guard admits(window), let key = Key(window) else { return }
        keys.append(key)
    }
}

extension Transactions {
    // Reserve space for a hold before any effect. Only an arrival that
    // escaped settlement can reach the next worker's negative filter.
    package func discovered(_ window: ManagedWindow, slot: Int, hint: Placement, floating: Bool,
                            holds: inout AdmissionHolds) throws -> Outcome {
        guard !uncertain, desk.home(window) == nil, holds.admits(window) else { throw TrialError.refused }
        defer {
            if uncertain && desk.home(window) == nil { holds.hold(window) }
        }
        if floating { return try apply(.arrived(window, slot, hint, floating: true)) }
        return try placeArrival(window, slot: slot, hint: hint)
    }
}
