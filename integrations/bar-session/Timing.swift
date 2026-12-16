// Keep a fixed-size tail of local durations. No event contents, wall-clock
// timestamps or per-window information travel to the supervisor.
package struct Timing: Sendable {
    private var values: [UInt64] = []
    private var cursor = 0
    package private(set) var count: UInt64 = 0
    package private(set) var worstUS: UInt64 = 0
    package init() {}

    package mutating func record(ns: UInt64) {
        let micros = ns / 1_000 + (ns % 1_000 == 0 ? 0 : 1)
        count &+= 1
        worstUS = max(worstUS, micros)
        if values.count < 128 { values.append(micros) }
        else {
            values[cursor] = micros
            cursor = (cursor + 1) % 128
        }
    }

    package var p95US: UInt64? {
        guard values.count >= 20 else { return nil }
        return values.sorted()[(values.count * 95 - 1) / 100]
    }
}
