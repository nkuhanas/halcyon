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
    package init() {}

    package mutating func restart(at now: UInt64) { start = now }
    package mutating func clear() { start = nil }
    package func next(after now: UInt64) -> UInt64? {
        guard let start, now >= start else { return nil }
        for ms in Self.offsets {
            let next = start + ms * Clock.ms
            if next > now { return next }
        }
        return nil
    }
}
