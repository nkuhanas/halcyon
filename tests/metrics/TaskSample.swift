import Darwin
import Dispatch

// Process counters for the offline qualification executables. No PID selection,
// subprocess inspection or coupling to the login service and its system adapters.
package struct TaskSample: Codable, Sendable {
    package let uptimeNs, cpuNs, interrupts, packageWakeups, energyNJ: UInt64
    package let residentBytes, physicalBytes, maxPhysicalBytes: UInt64
    package let liveBlocks, liveHeapBytes, heapReservedBytes: UInt64

    package static func read() -> Self {
        var usage = rusage_info_v6()
        // RUSAGE_INFO_V6 supplies the size of this nonescaping libproc output.
        let status = withUnsafeMutablePointer(to: &usage) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(getpid(), RUSAGE_INFO_V6, $0)
            }
        }
        var clock = mach_timebase_info_data_t()
        guard status == 0, mach_timebase_info(&clock) == KERN_SUCCESS, clock.denom != 0 else {
            fatalError("Task counters unavailable. Measurements cannot be qualified.")
        }
        let cpu = Double(usage.ri_user_time + usage.ri_system_time) * Double(clock.numer) / Double(clock.denom)
        var heap = malloc_statistics_t()
        malloc_zone_statistics(nil, &heap)
        return Self(
            uptimeNs: DispatchTime.now().uptimeNanoseconds, cpuNs: UInt64(cpu),
            interrupts: usage.ri_interrupt_wkups, packageWakeups: usage.ri_pkg_idle_wkups, energyNJ: usage.ri_energy_nj,
            residentBytes: usage.ri_resident_size, physicalBytes: usage.ri_phys_footprint,
            maxPhysicalBytes: usage.ri_lifetime_max_phys_footprint, liveBlocks: UInt64(heap.blocks_in_use),
            liveHeapBytes: UInt64(heap.size_in_use), heapReservedBytes: UInt64(heap.size_allocated))
    }
}
