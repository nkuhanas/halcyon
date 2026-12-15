import CoreAudio
import Darwin
import DesktopCore
import Foundation
import IOKit.ps
import IOKit.pwr_mgt
import Metal
import Network
import WindowInventory

// Only an explicitly started session constructs a path monitor. No destination,
// interface name, location permission, DNS lookup or network probe is involved.
enum Link: Sendable, Equatable {
    case pending, down, wifi, ethernet, other

    init(_ path: NWPath) {
        if path.status != .satisfied { self = .down }
        else if path.usesInterfaceType(.wifi) { self = .wifi }
        else if path.usesInterfaceType(.wiredEthernet) { self = .ethernet }
        else { self = .other }
    }
}

// This value is confined to the passive telemetry lane. Measurement never
// happens on the UI thread, in the reducer, or once per rendering surface.
// Capacity and power source have independent availability.
package enum BatterySupply: Equatable {
    case adapter, internalBattery, unknown

    package init(_ state: String?) {
        switch state {
        case kIOPSACPowerValue: self = .adapter
        case kIOPSBatteryPowerValue: self = .internalBattery
        default: self = .unknown
        }
    }
}

struct Telemetry {
    private var priorCPU: [UInt32] = []
    private var clock: DateFormatter?

    mutating func sample(_ module: RailModule, link: Link, at now: Tick) -> MetricReading {
        func reading(_ value: String, _ detail: String, _ quality: Quality = .verified) -> MetricReading {
            MetricReading(
                module: module, value: value, detail: detail, quality: quality, sampledAt: now, ttl: module.ttl)
        }
        switch module {
        case .cpu:
            guard let current = cpuTicks() else { return .unknown(module, "CPU counters unavailable") }
            defer { priorCPU = current }
            guard priorCPU.count == current.count else { return .unknown(module, "Collecting a second CPU sample") }
            let delta = zip(current, priorCPU).map { UInt64($0 &- $1) }
            let total = delta.reduce(0, +)
            guard total > 0 else { return .unknown(module, "No elapsed CPU ticks") }
            let busy = total - delta[Int(CPU_STATE_IDLE)]
            return reading("\(busy * 100 / total)%", "Busy CPU ticks across all cores")
        case .memory:
            guard let memory = activeMemory() else { return .unknown(module, "Memory statistics unavailable") }
            return reading("\(memory)%", "Estimate from active, wired and compressed memory", .partial)
        case .disk:
            var info = statfs()
            guard statfs("/", &info) == 0, info.f_blocks > 0, info.f_bavail <= info.f_blocks else {
                return .unknown(module, "Startup volume unavailable")
            }
            let fraction = Double(info.f_bavail) / Double(info.f_blocks)
            let gb = Double(info.f_bavail) * Double(info.f_bsize) / 1_000_000_000
            return reading("\(Int((100 * (1 - fraction)).rounded()))%",
                           "\(Int(gb)) GB available on startup volume · APFS space can be shared")
        case .volume:
            return output(at: now)
        case .clock:
            let formatter: DateFormatter
            if let clock { formatter = clock }
            else {
                formatter = DateFormatter()
                formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.dateFormat = "HH:mm"
                clock = formatter
            }
            formatter.timeZone = .autoupdatingCurrent
            return reading(formatter.string(from: Date()), "Local time")
        case .network:
            let value: String
            switch link {
            case .pending: return .unknown(module, "Waiting for the network path")
            case .down: value = "Down"
            case .wifi: value = "Wi-Fi"
            case .ethernet: value = "Wired"
            case .other: value = "Link"
            }
            return reading(value, "Default system path · internet access and exit route untested", .partial)
        case .battery:
            return battery(at: now)
        case .sleep:
            var snapshot: Unmanaged<CFDictionary>?
            guard IOPMCopyAssertionsStatus(&snapshot) == kIOReturnSuccess,
                let assertions = snapshot?.takeRetainedValue() as? [String: Any],
                let idle = assertions["PreventUserIdleSystemSleep"] as? NSNumber
            else { return .unknown(module, "System assertions unavailable") }
            return reading(idle.boolValue ? "Held" : "Clear",
                           "Idle system sleep assertion · lid and sleep policy unknown", .partial)
        case .gpu:
            // Device discovery only. Never submit GPU work or infer load from
            // the existence of an accelerator.
            let present = MTLCreateSystemDefaultDevice() != nil
            return .unknown(module, present ? "Metal device present · GPU load unavailable" : "No default Metal device")
        case .vpn:
            // A point-to-point interface may serve unrelated OS features.
            // Publish a limited link fact, never an inferred VPN or vendor state.
            guard let link = pointToPoint() else { return .unknown(module, "No interface evidence") }
            let state = link ? "Point-to-point link up" : "No active point-to-point link observed"
            return reading("?", state + " · VPN, Tailscale and exit route unverified", .partial)
        case .workspaces: return .unknown(module, "Native observation cannot verify workspace membership")
        }
    }

    private func pointToPoint() -> Bool? {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let head else { return nil }
        defer { freeifaddrs(head) }
        var row: UnsafeMutablePointer<ifaddrs>? = head
        let flags = UInt32(IFF_UP | IFF_POINTOPOINT | IFF_RUNNING)
        for _ in 0..<4096 {
            guard let current = row else { return false }
            if current.pointee.ifa_flags & flags == flags { return true }
            row = current.pointee.ifa_next
        }
        return nil
    }

    private func cpuTicks() -> [UInt32]? {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        var info = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.stride)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard status == KERN_SUCCESS else { return nil }
        return [info.cpu_ticks.0, info.cpu_ticks.1, info.cpu_ticks.2, info.cpu_ticks.3]
    }

    private func activeMemory() -> Int? {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: stats) / MemoryLayout<integer_t>.stride)
        let status = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        let total = ProcessInfo.processInfo.physicalMemory
        guard status == KERN_SUCCESS, total > 0 else { return nil }
        let pages = UInt64(stats.active_count) + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)
        return Int(min(100, pages * UInt64(getpagesize()) * 100 / total))
    }

    private func battery(at now: Tick) -> MetricReading {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
            let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        else { return .unknown(.battery, "Power source data unavailable") }
        for source in list.prefix(16) {
            guard let row = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                row[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                let current = row[kIOPSCurrentCapacityKey] as? Int,
                let max = row[kIOPSMaxCapacityKey] as? Int, max > 0, (0...max).contains(current)
            else { continue }
            let percent = Int((100 * Double(current) / Double(max)).rounded())
            let supply = BatterySupply(row[kIOPSPowerSourceStateKey] as? String)
            var detail = switch supply {
            case .adapter: "External power"
            case .internalBattery: "Internal battery"
            case .unknown: "Power source unknown"
            }
            if row[kIOPSIsChargingKey] as? Bool == true { detail += " · charging" }
            if supply == .adapter, let adapter = IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() as? [String: Any],
                let watts = adapter[kIOPSPowerAdapterWattsKey] as? Int, watts > 0
            { detail += " · \(watts) W adapter" }
            return MetricReading(
                module: .battery, value: "\(percent)%", detail: detail,
                quality: supply == .unknown ? .partial : .verified, sampledAt: now, ttl: RailModule.battery.ttl)
        }
        return .unknown(.battery, "No readable internal battery")
    }

    private func audioProperty(
        object: AudioObjectID, selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope
    ) -> UInt32? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        var data: UInt32 = 0
        var size = UInt32(MemoryLayout.size(ofValue: data))
        guard AudioObjectHasProperty(object, &address),
            AudioObjectGetPropertyData(object, &address, 0, nil, &size, &data) == noErr,
            size == MemoryLayout<UInt32>.size else { return nil }
        return data
    }

    private func output(at now: Tick) -> MetricReading {
        func device() -> AudioObjectID? {
            audioProperty(object: AudioObjectID(kAudioObjectSystemObject),
                          selector: kAudioHardwarePropertyDefaultOutputDevice, scope: kAudioObjectPropertyScopeGlobal)
        }
        guard let id = device(), id != kAudioObjectUnknown else { return .unknown(.volume, "No default output") }
        let mute = audioProperty(object: id, selector: kAudioDevicePropertyMute, scope: kAudioDevicePropertyScopeOutput)
        let bits = audioProperty(
            object: id, selector: kAudioDevicePropertyVolumeScalar, scope: kAudioDevicePropertyScopeOutput)
        guard device() == id else { return .unknown(.volume, "Default output changed while sampling") }
        let value: String
        if let mute, mute != 0 { value = "Mute" }
        else if let bits, (0...1).contains(Float(bitPattern: bits)) {
            value = "\(Int((100 * Float(bitPattern: bits)).rounded()))%"
        } else {
            return .unknown(.volume, "Default output lacks a readable master level")
        }
        return MetricReading(module: .volume, value: value,
                             detail: mute == nil ? "Output level · mute unknown" : "Default output",
                             quality: mute == nil ? .partial : .verified, sampledAt: now, ttl: RailModule.volume.ttl)
    }
}
