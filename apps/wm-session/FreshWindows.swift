import Darwin
import DesktopCore
import OwnerDesktop
import WindowPlanner

// A visible row alone is not evidence of creation. Seed with the complete
// inventory, including hidden windows. One omitted cut cannot manufacture a
// birth. The record authorizes no focus or activation, even for a new app.
package struct FreshWindows {
    package struct Origin {
        let pid: pid_t
        let birth: UInt64
        let alias: UInt32
        package let first: UInt64
        let slot: Int
        let anchor: ManagedWindow?
        let topology: UInt64

        func live(at now: UInt64) -> Bool { now >= first && now - first < 6 * Clock.second }

        package func placement(for window: ManagedWindow, in desk: OwnerDesk,
                               now: UInt64) -> (slot: Int, anchor: WindowID?)? {
            guard live(at: now), window.process == UInt64(pid), window.birth == birth,
                  window.alias == UInt64(alias), topology == desk.layout.version.topology,
                  desk.layout.panel(for: Slot.id(slot)) != nil else { return nil }
            let valid = anchor.flatMap { desk.home($0) == Slot.id(slot) ? $0.id : nil }
            return (slot, valid)
        }

        // A regular app can publish a window before AX exposes the handle,
        // role or size. These are additional cuts, never a repeating timer.
        package func next(after now: UInt64) -> UInt64? {
            guard live(at: now) else { return nil }
            for ms: UInt64 in [70, 105, 162, 250, 400, 630, 920] {
                let at = first + ms * Clock.ms
                if at > now { return at }
            }
            return nil
        }
    }

    private var previous: [UInt32: pid_t]?
    private var older: [UInt32: pid_t] = [:]
    private var observed: UInt64 = 0
    private var generation: UInt64 = 0
    private var candidates: [UInt32: Origin] = [:]
    package init() {}

    package mutating func observe(_ owners: [UInt32: pid_t], desk: OwnerDesk, at now: UInt64,
                                 generation: UInt64, identify: (UInt32, pid_t) -> UInt64?) {
        defer {
            older = previous ?? [:]
            previous = owners
            observed = now
            self.generation = generation
        }
        guard let prior = previous, self.generation == generation,
              now >= observed, now - observed < 2 * Clock.second else {
            candidates.removeAll()
            previous = nil
            return
        }
        if !candidates.isEmpty {
            candidates = candidates.filter { owners[$0.key] == $0.value.pid && $0.value.live(at: now) }
        }
        for (alias, pid) in owners where prior[alias] != pid && older[alias] != pid {
            guard candidates.count < OwnerDesk.limit else { break }
            guard pid > 1, alias != 0, let birth = identify(alias, pid), birth > 0 else { continue }
            candidates[alias] = Origin(pid: pid, birth: birth, alias: alias, first: now,
                                       slot: desk.selected, anchor: desk.selection,
                                       topology: desk.layout.version.topology)
        }
    }

    package func origin(_ alias: UInt32, pid: pid_t) -> Origin? {
        guard let origin = candidates[alias], origin.pid == pid else { return nil }
        return origin
    }

    package mutating func remove(_ alias: UInt32) { candidates[alias] = nil }
}

// Some apps hide a window when it closes and show the same one, under the same
// number, when they reopen. Once a retired window has left the screen, its
// return is a new arrival for ordinary discovery, with no inherited home.
package struct RetiredWindows {
    private var left: [UInt32: Bool] = [:]
    package init() {}

    package mutating func retire(_ alias: UInt32) { left[alias] = false }

    /// `visible` is nil once the window no longer exists.
    package mutating func reopened(visible: (UInt32) -> Bool?) -> [UInt32] {
        var back: [UInt32] = []
        for (alias, gone) in left {
            switch visible(alias) {
            case nil: left[alias] = nil
            case false?: left[alias] = true
            case true?:
                guard gone else { continue }
                left[alias] = nil
                back.append(alias)
            }
        }
        return back
    }
}

// File-open actions and freshly started GUI apps can publish their first
// surface just after the launch notification. The app has no AX subscription
// yet. Only one finite burst is outstanding across the desktop.
package struct ApplicationProbe {
    private var start: UInt64?
    package init() {}
    package mutating func launched(at now: UInt64) { start = now }
    package mutating func next(after now: UInt64) -> UInt64? {
        guard let start, now >= start else { return nil }
        for ms: UInt64 in [32, 100, 230, 450] {
            let at = start + ms * Clock.ms
            if at > now { return at }
        }
        self.start = nil
        return nil
    }
}

// Decide where an independently identified regular surface belongs.
// An application becoming frontmost says nothing about which of its
// windows is new. Placement does not grant permission to raise a window.
package struct ArrivalChoice {
    package let window: ManagedWindow
    package let slot: Int
    package let hint: Placement
    package let background: Bool
    private let priority: Int
    private let observed: UInt64

    package init?(window: ManagedWindow, focused: Bool, home: Int?, utility: Int?,
                  sibling: SiblingOrigin?, origin: FreshWindows.Origin?,
                  desk: OwnerDesk, pointer: PointerSample?, now: UInt64) {
        let fresh = origin?.placement(for: window, in: desk, now: now)
        if focused { priority = 0 }
        else if home != nil { priority = 1 }
        else if utility != nil { priority = 2 }
        else if sibling != nil { priority = 3 }
        else if fresh != nil { priority = 4 }
        else { return nil }

        self.window = window
        background = !focused
        observed = origin?.first ?? now
        slot = home ?? utility ?? fresh?.slot ?? sibling?.slot ?? desk.selected
        let placement = fresh?.slot == slot ? fresh?.anchor : nil
        let related = sibling?.slot == slot ? sibling?.anchor.id : nil
        let current = slot == desk.selected
        hint = Placement(anchor: placement ?? related ?? (current ? desk.selection?.id : nil),
                         pointer: current ? pointer : nil)
    }

    // Alias only breaks work scheduling ties between independently joined
    // windows. It cannot break a tie between possible AX handles.
    package func precedes(_ other: Self) -> Bool {
        (priority, observed, window.alias) < (other.priority, other.observed, other.window.alias)
    }
}

// A foreground change can occur inside one application. This is a reason
// to ask for new evidence, never permission to adopt a stale window.
package struct DeferredWindow {
    private let pid: pid_t
    private let activation, focus: UInt64

    package init(pid: pid_t, activation: UInt64, focus: UInt64) {
        self.pid = pid
        self.activation = activation
        self.focus = focus
    }

    package func remains(owner: pid_t?, active: pid_t?, activation: UInt64, focus: (pid_t) -> UInt64) -> Bool {
        owner == pid && (active != pid || (self.activation == activation && self.focus == focus(pid)))
    }
}

package enum DiscoveryOrder {
    package static func processes(_ eligible: Set<pid_t>, after last: pid_t?, ticket: pid_t?) -> [pid_t] {
        let sorted = eligible.sorted()
        let index = last.flatMap { previous in sorted.firstIndex { $0 > previous } } ?? 0
        var result = Array(sorted[index...] + sorted[..<index])
        if let ticket, ticket != last, let at = result.firstIndex(of: ticket), at > 0 {
            result.insert(result.remove(at: at), at: 0)
        }
        return result
    }
}

// No paths, titles, app names, window numbers or key history. A read miss
// is a probe, not a count of lost windows. Timing starts at the first usable
// server row and ends at a verified membership commit.
package struct DiscoveryCosts {
    package struct Summary: Equatable, Codable, Sendable {
        package let placed, background, numbered: Int
        package let readMisses, ambiguousReads, budgetYields: Int
        package let verifiedNS: Ranges?
        package let samples: Int
    }
    private var placed = 0, background = 0, numbered = 0
    private var samples: [UInt64] = []
    var readMisses = 0, ambiguousReads = 0, budgetYields = 0
    package init() {}

    package mutating func committed(first: UInt64?, verified: UInt64, background: Bool, numbered: Bool) {
        placed += 1
        if background { self.background += 1 }
        if numbered { self.numbered += 1 }
        if let first, verified >= first, samples.count < 2_048 { samples.append(verified - first) }
    }

    package var summary: Summary? {
        guard placed + readMisses + ambiguousReads + budgetYields != 0 else { return nil }
        return Summary(placed: placed, background: background, numbered: numbered,
                       readMisses: readMisses, ambiguousReads: ambiguousReads, budgetYields: budgetYields,
                       verifiedNS: samples.isEmpty ? nil : Ranges(samples), samples: samples.count)
    }
}
