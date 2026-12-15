import Darwin
import DesktopCore

// Cumulative counters for the responding process only. Collected on health requests,
// never on each notification. Whole-tree measurement is intentionally independent.
package struct ProcessUsage: Codable, Sendable {
    package let residentBytes, physicalBytes, maxPhysicalBytes: UInt64
    package let interrupts, packageWakeups, cpuNs: UInt64
    package let liveBlocks, liveHeapBytes, heapReservedBytes: UInt64?

    package static func sample() -> Self? {
        var info = rusage_info_v6()
        // libproc declares an opaque rusage_info_t pointer. RUSAGE_INFO_V6 selects
        // the matching stack storage for this synchronous, nonescaping call.
        let result = withUnsafeMutablePointer(to: &info) { p in
            p.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(getpid(), RUSAGE_INFO_V6, $0)
            }
        }
        var base = mach_timebase_info_data_t()
        guard result == 0, mach_timebase_info(&base) == KERN_SUCCESS, base.denom != 0 else { return nil }
        var heap = malloc_statistics_t()
        malloc_zone_statistics(nil, &heap)
        let ticks = info.ri_user_time + info.ri_system_time
        let ns = UInt64(Double(ticks) * Double(base.numer) / Double(base.denom))
        return Self(
            residentBytes: info.ri_resident_size, physicalBytes: info.ri_phys_footprint,
            maxPhysicalBytes: info.ri_lifetime_max_phys_footprint,
            interrupts: info.ri_interrupt_wkups, packageWakeups: info.ri_pkg_idle_wkups,
            cpuNs: ns,
            // Instrumented allocators can bypass the Darwin zone introspector.
            liveBlocks: heap.blocks_in_use > 0 ? UInt64(heap.blocks_in_use) : nil,
            liveHeapBytes: heap.blocks_in_use > 0 ? UInt64(heap.size_in_use) : nil,
            heapReservedBytes: heap.blocks_in_use > 0 ? UInt64(heap.size_allocated) : nil)
    }
}
