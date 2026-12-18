import Darwin
import DesktopCore

// mach-continuous-derived monotonic nanoseconds. Never use wall time for expiry.
@inline(__always) package func monotonic() -> Tick { clock_gettime_nsec_np(CLOCK_MONOTONIC) }
package let ms: Tick = 1_000_000
package let sec: Tick = 1_000_000_000
