import Darwin
import Foundation
import IOKit.ps

// A CPU measurement always has two ends. The counters wrap individually.
// Do not interpret a reboot, reset, or a missing first sample as zero load.
package struct CPUTicks: Codable, Equatable, Sendable {
    private let user, system, idle, nice: UInt32

    package init(user: UInt32, system: UInt32, idle: UInt32, nice: UInt32) {
        self.user = user
        self.system = system
        self.idle = idle
        self.nice = nice
    }

    package func busy(since prior: Self) -> Int? {
        let work = UInt64(user &- prior.user) + UInt64(system &- prior.system) + UInt64(nice &- prior.nice)
        let total = work + UInt64(idle &- prior.idle)
        // Even a minute at 1,000 ticks per second across 256 cores fits.
        guard total > 0, total <= 16_000_000 else { return nil }
        return Int((100 * work + total / 2) / total)
    }
}

package struct MemoryUse: Sendable {
    package let percent: Int
    package let gibibytes: Double

    package init?(freePercent: Int, physicalBytes: UInt64) {
        guard (0...100).contains(freePercent), physicalBytes > 0 else { return nil }
        percent = 100 - freePercent
        gibibytes = Double(physicalBytes) * Double(percent) / 100 / 1_073_741_824
    }
}

package struct StartupDisk: Sendable {
    package let percent: Int
    package let remainingGB: UInt64

    package init?(capacity: UInt64, available: UInt64, blockSize: UInt64) {
        guard capacity > 0, available <= capacity, blockSize > 0,
              capacity <= UInt64.max / blockSize else { return nil }
        // Available space is shared between volumes in the startup APFS
        // container. The bytes belonging to the sealed system image aren't
        // an estimate of the space consumed by the whole container.
        percent = Int((100 * (1 - Double(available) / Double(capacity))).rounded(.toNearestOrEven))
        remainingGB = (available * blockSize) / 1_000_000_000
    }
}

package enum BatterySupply: Equatable, Sendable {
    case adapter, internalBattery, unknown

    package init(_ state: String?) {
        switch state {
        case kIOPSACPowerValue: self = .adapter
        case kIOPSBatteryPowerValue: self = .internalBattery
        default: self = .unknown
        }
    }
}

package struct Battery: Sendable {
    package let percent: Int?
    package let supply: BatterySupply
    package let charging: Bool?
    package let adapterWatts: Int?

    package init(current: Int?, maximum: Int?, supply: BatterySupply, charging: Bool?, watts: Int?) {
        if let current, let maximum, maximum > 0, (0...maximum).contains(current) {
            percent = Int((100 * Double(current) / Double(maximum)).rounded())
        } else {
            percent = nil
        }
        self.supply = supply
        self.charging = charging
        if supply == .adapter, let watts, watts > 0 {
            adapterWatts = watts
        } else {
            adapterWatts = nil
        }
    }
}

// The preview and the five live meters use the same read-only sources.
// No workspace, Accessibility, screen, bar, or process enumeration here.
package enum Sensors {
    package static func cpu() -> CPUTicks? {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        var info = host_cpu_load_info_data_t()
        let required = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.stride)
        var count = required
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(required)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS, count == required else { return nil }
        return CPUTicks(user: info.cpu_ticks.0, system: info.cpu_ticks.1,
                        idle: info.cpu_ticks.2, nice: info.cpu_ticks.3)
    }

    package static func memory() -> MemoryUse? {
        // The existing RAM pill uses the complement of memory_pressure -Q.
        // Keep this pressure measure distinct from allocated or resident bytes.
        var level: Int32 = -1
        var size = MemoryLayout.size(ofValue: level)
        guard sysctlbyname("kern.memorystatus_level", &level, &size, nil, 0) == 0,
              size == MemoryLayout.size(ofValue: level) else { return nil }
        return MemoryUse(freePercent: Int(level), physicalBytes: ProcessInfo.processInfo.physicalMemory)
    }

    package static func disk() -> StartupDisk? {
        var info = statfs()
        guard statfs("/", &info) == 0 else { return nil }
        return StartupDisk(capacity: info.f_blocks, available: info.f_bavail, blockSize: UInt64(info.f_bsize))
    }

    package static func battery() -> Battery? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef],
              list.count <= 16 else { return nil }
        for source in list {
            guard let row = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  row[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
            let supply = BatterySupply(row[kIOPSPowerSourceStateKey] as? String)
            var watts: Int?
            if supply == .adapter,
               let adapter = IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() as? [String: Any] {
                watts = adapter[kIOPSPowerAdapterWattsKey] as? Int
            }
            return Battery(current: row[kIOPSCurrentCapacityKey] as? Int,
                           maximum: row[kIOPSMaxCapacityKey] as? Int,
                           supply: supply, charging: row[kIOPSIsChargingKey] as? Bool, watts: watts)
        }
        return nil
    }
}
