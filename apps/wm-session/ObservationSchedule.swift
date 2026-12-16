// Absolute monotonic nanoseconds. A hint only asks for a cut. A hint
// received during an AX call stays pending, behind any owner command.
package struct ObservationSchedule {
    private var idle: UInt64 = 0
    private var earliest: UInt64 = 0
    package private(set) var expedited: UInt64?
    package init() {}

    package mutating func request(_ when: UInt64) {
        let due = max(when, earliest)
        expedited = min(expedited ?? due, due)
    }

    package func ready(_ now: UInt64) -> Bool {
        now >= idle || expedited.map { now >= $0 } == true
    }

    package mutating func begin(_ now: UInt64) {
        idle = now + 650 * Clock.ms
        earliest = now + 8 * Clock.ms
        if let deadline = expedited {
            expedited = deadline <= now ? nil : max(deadline, earliest)
        }
    }
}

// While a callback is waiting for its window, an immediately adjacent
// census can legitimately precede WindowServer. This finite sequence
// shares the ordinary controller's one in-flight observation and timer.
package struct WindowProbe {
    private static let offsets: [UInt64] = [8, 18, 32, 52, 80, 116, 160, 216, 284, 364, 456, 560, 680]
    private var start: UInt64?
    // A new WindowServer row can precede its usable AX handle. Once
    // per launch, bound this second wait independently of process age.
    private var seen: UInt64?
    private static let settling: [UInt64] = [8, 18, 30, 46, 66, 94, 132, 184]
    package init() {}

    package mutating func restart(at now: UInt64) { start = now; seen = nil }
    package mutating func clear() { start = nil; seen = nil }
    package mutating func candidate(at now: UInt64) {
        if start != nil, seen == nil { seen = now }
    }
    package func next(after now: UInt64) -> UInt64? {
        func upcoming(_ origin: UInt64?, _ offsets: [UInt64]) -> UInt64? {
            guard let origin else { return nil }
            for ms in offsets {
                let next = origin + ms * Clock.ms
                if next > now { return next }
            }
            return nil
        }
        guard let start, now >= start else { return nil }
        let regular = upcoming(start, Self.offsets)
        guard let early = upcoming(seen, Self.settling) else { return regular }
        return min(regular ?? early, early)
    }
}
// No queued user intent or pointer sample survives a sleep boundary. A
// wake hint starts a quiet interval. The caller must also verify the live
// console, lock state and exact topology before committing a resumption.
package struct SessionRest {
    package private(set) var suspended = false
    private var earliest: UInt64?
    package init() {}
    package mutating func sleep() { suspended = true; earliest = nil }
    package mutating func wake(_ now: UInt64) {
        if suspended { earliest = now + 650 * Clock.ms }
    }
    package func ready(_ now: UInt64) -> Bool {
        suspended && earliest.map { now >= $0 } == true
    }
    package mutating func resumed() { suspended = false; earliest = nil }
}
