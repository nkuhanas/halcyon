import Foundation
import SuiteModel
import SystemMeters
import HalcyonAppearance

package enum Module: String, CaseIterable, Sendable, Codable {
    case cpu, memory, gpu, disk, volume, network, vpn, clip, sleep, battery, clock

    package static let left: [Self] = [.cpu, .memory, .gpu, .disk, .volume, .network, .vpn]
    package static let right: [Self] = [.clip, .sleep, .battery, .clock]

    package var name: String {
        switch self {
        case .cpu: "CPU"
        case .memory: "RAM"
        case .gpu: "GPU"
        case .disk: "DISK"
        case .volume: "VOL"
        case .network: "LINK"
        case .vpn: "VPN"
        case .clip: "Clipping"
        case .sleep: "Sleep"
        case .battery: "BAT"
        case .clock: "Clock"
        }
    }

    package var lifetime: UInt64 {
        let seconds: UInt64 = switch self {
        case .cpu, .memory: 7
        case .gpu: 10
        case .volume, .disk, .clip, .sleep: 16
        case .network: 40
        case .battery: 65
        case .vpn: 32
        case .clock: 70
        }
        return seconds * 1_000_000_000
    }
}

/// The shared feed schedules only enabled modules. An explicit keep-awake
/// policy can outlive its visible control. It is the only background demand.
package enum ReadingJob: CaseIterable, Sendable {
    case quick, gpu, disk, audio, network, power, sleep, exit, clip

    package var interval: UInt64 {
        let seconds: UInt64 = switch self {
        case .quick: 2
        case .gpu: 3
        case .disk, .sleep, .clip: 5
        case .audio: 10
        case .power, .network: 30
        case .exit: 15
        }
        return seconds * 1_000_000_000
    }

    package static func required(_ modules: Set<Module>, maintainsSleep: Bool) -> Set<Self> {
        var jobs: Set<Self> = maintainsSleep ? [.sleep] : []
        for module in modules {
            switch module {
            case .cpu, .memory: jobs.insert(.quick)
            case .gpu: jobs.insert(.gpu)
            case .disk: jobs.insert(.disk)
            case .volume: jobs.insert(.audio)
            case .network: jobs.insert(.network)
            case .vpn: jobs.insert(.exit)
            case .battery: jobs.insert(.power)
            case .clip: jobs.insert(.clip)
            case .sleep: jobs.insert(.sleep)
            case .clock: break
            }
        }
        return jobs
    }
}

// Keep meter state independent of the current display palette.
package enum Ink: Sendable {
    case text, subtle, dim, blue, lavender, yellow, green, red, peach, maroon

    init(_ value: Tint) {
        switch value {
        case .yellow: self = .yellow
        case .peach: self = .peach
        case .red: self = .red
        case .green: self = .green
        case .maroon: self = .maroon
        case .subtext: self = .subtle
        case .dim: self = .dim
        case .lavender: self = .lavender
        }
    }

    func resolve(_ colors: DesktopTheme.Colors) -> UInt32 {
        switch self {
        case .text: colors.text
        case .subtle: colors.subtle
        case .dim: colors.dim
        case .blue: colors.blue
        case .lavender: colors.lavender
        case .yellow: colors.yellow
        case .green: colors.green
        case .red: colors.red
        case .peach: colors.peach
        case .maroon: colors.maroon
        }
    }
}

package struct Output: Equatable, Sendable {
    package let device: UInt32
    package let percent: Int?
    package let muted: Bool?
    package let canMute, canAdjust: Bool
    package init(device: UInt32, percent: Int?, muted: Bool?, canMute: Bool, canAdjust: Bool) {
        self.device = device
        self.percent = percent
        self.muted = muted
        self.canMute = canMute
        self.canAdjust = canAdjust
    }
}

package enum Destination: Equatable, Hashable, Sendable {
    case workspace(Int)
    case volume(UInt32?)
    case openVPN
    case sleep(disabled: Bool)
    case about
    case clip
    case memory
}

package enum Carrier: String, Sendable {
    case ethernet = "ETH", wifi = "WIFI", offline = "OFFLINE"
}

package enum ExitState: Sendable {
    case online, starting, absent, unknown

    package init(_ data: Data) { self.init(TunnelSample(data)) }

    package init(_ sample: TunnelSample) {
        if sample.starting { self = .starting; return }
        switch sample.state {
        case .exitOnline: self = .online
        case .exitOffline, .connected, .offline: self = .absent
        case .unknown: self = .unknown
        }
    }
}

package struct Value: Equatable, Sendable {
    package let text, compact, hint: String
    package let color: Ink
    package let target: Destination?
    package let available: Bool

    package init(_ text: String, _ color: Ink, _ hint: String, short: String? = nil,
                 target: Destination? = nil, available: Bool = true) {
        self.text = text
        self.color = color
        self.hint = hint
        self.compact = short ?? text
        self.target = target
        self.available = available
    }

    package static func missing(_ module: Module) -> Self {
        let target: Destination? = switch module {
        case .vpn: .openVPN
        case .clock: .about
        case .memory: .memory
        case .volume: .volume(nil)
        case .clip: .clip
        default: nil
        }
        let short = module == .sleep || module == .clip ? "?" : module.name + " ?"
        return Self(short, Ink.dim, module.name + " unavailable", target: target, available: false)
    }

    private init(_ label: Label, _ hint: String, short: String? = nil, target: Destination? = nil) {
        self.init(label.text, Ink(label.color),
                  hint, short: short, target: target, available: label.available)
    }

    package static func cpu(_ busy: Int?) -> Self {
        Self(.cpu(busy), "CPU busy time over the last sample interval")
    }
    package static func memory(_ reading: MemoryUse?) -> Self {
        Self(.memory(reading), "Memory pressure · Click to see processes by memory use",
             short: reading.map { "RAM \($0.percent)%" }, target: .memory)
    }
    package static func disk(_ reading: StartupDisk?) -> Self {
        Self(.disk(reading), "Startup disk · available GB and shared capacity used",
             short: reading.map { "DISK \($0.percent)%" })
    }
    package static func battery(_ reading: Battery?) -> Self {
        Self(.battery(reading), reading?.supply == .adapter
             ? "Battery · connected adapter rating in watts" : "Battery charge",
             short: reading?.percent.map { "BAT \($0)%" })
    }
    package static func clock(_ date: Date, zone: TimeZone = .current) -> Self {
        let label = Label.clock(date, zone: zone)
        return Self(label, "Halcyon · Click for settings · Right-click for activity",
                    short: String(label.text.suffix(8)), target: .about)
    }
    package static func gpu(_ percent: Int?) -> Self {
        guard let percent, (0...100).contains(percent) else { return .missing(.gpu) }
        return Self("GPU \(percent)%", percent >= 90 ? Ink.red : percent >= 75 ? Ink.yellow : Ink.peach,
                    "Apple GPU · driver-reported utilization")
    }
    package static func volume(_ output: Output?) -> Self {
        guard let output else { return .missing(.volume) }
        let muted = output.muted == true
        let text = muted ? "MUTED" : output.percent.map { "VOL \($0)%" } ?? "VOL N/A"
        let hints = [output.canMute ? "Click to mute or unmute" : nil, output.canAdjust ? "Scroll to adjust" : nil,
                     "Right-click for Sound settings"].compactMap { $0 }.joined(separator: " · ")
        return Self(text, muted ? Ink.red : output.percent == nil ? Ink.dim : Ink.green, hints,
                    target: .volume(output.device), available: output.percent != nil || muted)
    }
    package static func network(_ link: Carrier?) -> Self {
        guard let link else { return .missing(.network) }
        return Self(link.rawValue, link == .offline ? Ink.red : Ink.blue,
                    "Physical network interface · internet access untested")
    }
    package static func vpn(_ exit: ExitState) -> Self {
        let action = " · Click for Tailscale"
        switch exit {
        case .online: return Self("", Ink.green, "Selected exit node online" + action, target: .openVPN)
        case .starting: return Self("", Ink.yellow, "Tailscale starting" + action, target: .openVPN)
        case .absent: return Self("", Ink.red, "No online exit node" + action, target: .openVPN)
        case .unknown: return Self("", Ink.dim, "Exit status unavailable" + action, target: .openVPN, available: false)
        }
    }
    package static func clip(_ state: ClipState?) -> Self {
        let hint = ClipState.title(state) + (state.map { " · " + $0.detail } ?? "") + " · Click for controls"
        guard let state else { return Self("○", Ink.subtle, hint, target: .clip) }
        return Self(state.paused ? "◎" : "◉", state.paused ? Ink.yellow : Ink.red, hint, target: .clip)
    }
    package static func sleep(disabled: Bool?, timer: String? = nil) -> Self {
        guard let disabled else { return .missing(.sleep) }
        if let timer {
            return Self("◷", Ink.peach, timer + " · Right-click to end timer · Click to toggle system sleep",
                        target: .sleep(disabled: disabled))
        }
        return Self(disabled ? "☀" : "☾", disabled ? Ink.peach : Ink.subtle,
                    (disabled ? "Keep awake" : "Normal sleep") + " · Click to toggle with macOS authorization · Right-click for timers",
                    target: .sleep(disabled: disabled))
    }
}

package struct Metrics: Equatable, Sendable {
    private struct Sample: Equatable, Sendable {
        let value: Value
        let time: UInt64
    }
    private var samples: [Module: Sample] = [:]
    package init() {}

    package mutating func set(_ module: Module, _ value: Value, at time: UInt64) {
        guard time >= samples[module]?.time ?? 0 else { return }
        samples[module] = Sample(value: value, time: time)
    }
    package func read(at now: UInt64) -> [Module: Value] {
        Dictionary(uniqueKeysWithValues: Module.allCases.map { module -> (Module, Value) in
            guard let sample = samples[module], sample.time <= now, now - sample.time < module.lifetime
            else { return (module, Value.missing(module)) }
            return (module, sample.value)
        })
    }
}
