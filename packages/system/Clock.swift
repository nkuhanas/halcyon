import Darwin
import DesktopCore
import os

// mach-continuous-derived monotonic nanoseconds. Never use wall time for expiry.
package struct SystemClock: ObservationClock {
    package init() {}
    package func now() -> Tick { monotonic() }
}

@inline(__always) package func monotonic() -> Tick { clock_gettime_nsec_np(CLOCK_MONOTONIC) }
package let ms: Tick = 1_000_000
package let sec: Tick = 1_000_000_000

package enum Trace {
    package static let log = Logger(subsystem: "local.halcyon", category: "observer")
    package static let events = OSSignposter(subsystem: "local.halcyon", category: "pointsOfInterest")
    package static func point(
        _ label: StaticString, connection: UInt64 = 0, ticket: UInt64 = 0,
        sequence: UInt64 = 0, revision: UInt64 = 0
    ) {
        events.emitEvent(label, "peer \(connection) ticket \(ticket) read \(sequence) revision \(revision)")
    }
    package static func stage<T>(_ label: StaticString, _ body: () throws -> T) rethrows -> T {
        let state = events.beginInterval(label, id: events.makeSignpostID())
        defer { events.endInterval(label, state) }
        return try body()
    }
}
