import CoreAudio
import Darwin
import DesktopCore
import Foundation
import IOKit.pwr_mgt
import Metal
import Network
import SystemMeters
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

package typealias BatterySupply = SystemMeters.BatterySupply

// The read-only inventory and the bar share native counters, never a writer.
struct Telemetry {
    private var priorCPU: CPUTicks?
    private var clock: DateFormatter?

    mutating func sample(_ module: RailModule, link: Link, at now: Tick) -> MetricReading {
        func reading(_ value: String, _ detail: String, _ quality: Quality = .verified) -> MetricReading {
            MetricReading(
                module: module, value: value, detail: detail, quality: quality, sampledAt: now, ttl: module.ttl)
        }
        switch module {
        case .cpu:
            let current = Sensors.cpu()
            defer { priorCPU = current }
            guard let current else { return .unknown(module, "CPU counters unavailable") }
            guard let priorCPU, let busy = current.busy(since: priorCPU)
            else { return .unknown(module, "Collecting a second CPU sample") }
            return reading("\(busy)%", "Busy CPU ticks across all cores")
        case .memory:
            guard let memory = Sensors.memory() else { return .unknown(module, "Memory pressure unavailable") }
            return reading("\(memory.percent)%", "Pressure estimate from reclaimable memory headroom", .partial)
        case .disk:
            guard let disk = Sensors.disk() else { return .unknown(module, "Startup volume unavailable") }
            return reading("\(disk.percent)%",
                           "\(disk.remainingGB) GB available on startup volume · APFS space can be shared")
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

    private func battery(at now: Tick) -> MetricReading {
        guard let power = Sensors.battery(), let percent = power.percent else {
            return .unknown(.battery, "No readable internal battery")
        }
        var detail = switch power.supply {
        case .adapter: "External power"
        case .internalBattery: "Internal battery"
        case .unknown: "Power source unknown"
        }
        if power.charging == true { detail += " · charging" }
        if let watts = power.adapterWatts { detail += " · \(watts) W adapter" }
        return MetricReading(module: .battery, value: "\(percent)%", detail: detail,
                             quality: power.supply == .unknown ? .partial : .verified,
                             sampledAt: now, ttl: RailModule.battery.ttl)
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
