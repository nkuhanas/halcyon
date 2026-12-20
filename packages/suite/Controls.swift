import Foundation

/// Only the duration and kind cross the UI boundary. A timer never changes
/// lid policy or the system-wide preference.
package enum StayAwake: String, Codable, Sendable, CaseIterable {
    case system, display
}

package enum DurationChoice: Int, Codable, Sendable, CaseIterable {
    case quarterHour = 900, hour = 3600, fourHours = 14400, untilStopped = 0
}

package struct Hold: Codable, Equatable, Sendable {
    package let id: UUID
    package let kind: StayAwake
    package let duration: DurationChoice
    package let deadline: UInt64?

    package init(kind: StayAwake, duration: DurationChoice, now: UInt64) {
        id = UUID()
        self.kind = kind
        self.duration = duration
        deadline = duration == .untilStopped ? nil : now + UInt64(duration.rawValue) * 1_000_000_000
    }

    package func expired(_ now: UInt64) -> Bool { deadline.map { $0 <= now } ?? false }
}

package enum ServiceResult: String, Codable, Equatable, Sendable {
    case idle, working, confirmed, refused, unavailable, unconfirmed, changed
}

package struct PowerReading: Codable, Equatable, Sendable {
    package enum Supply: String, Codable, Sendable { case battery, adapter, unknown }
    package enum Guard: String, Codable, Sendable { case checking, normal, held, unconfirmed, unmanaged }
    package var disabled: Bool?
    package var lidClosed: Bool?
    package var supply: Supply = .unknown
    package var percent: Int?
    package var charging: Bool?
    package var adapterWatts: Int?
    package var batterySample: UInt64 = 0
    package var systemHeld = false
    package var displayHeld = false
    package var state: Guard = .checking
    package var hold: Hold?
    package var change: ServiceResult = .idle
    package var checks: UInt64 = 0
    package var attempts: UInt64 = 0
    package var sampled: UInt64 = 0
    package init() {}
}

package struct LoginItem: Codable, Equatable, Sendable {
    package let label: String
    package var running: Bool
    package var result: ServiceResult

    package init(label: String, running: Bool, result: ServiceResult = .idle) {
        self.label = label
        self.running = running
        self.result = result
    }
}

package struct SystemReading: Codable, Equatable, Sendable {
    package enum Network: String, Codable, Sendable { case wifi, ethernet, offline, unknown }
    package enum Tunnel: String, Codable, Sendable { case unknown, offline, connected, exitOnline, exitOffline }
    package var apps: [LoginItem] = []
    package var planID: UUID?
    package var configured = false
    package var startup: ServiceResult = .idle
    package var network: Network = .unknown
    package var tunnel: Tunnel = .unknown
    package var canRestore = false
    package var restoring: ServiceResult = .idle
    package var loginEnabled = false
    package var exitMatches: Bool?
    package var networkSample: UInt64 = 0
    package var tunnelSample: UInt64 = 0
    package init() {}
}

package struct MachineReading: Codable, Equatable, Sendable {
    package var power = PowerReading()
    package var system = SystemReading()
    package init() {}
}

package enum MachineAction: Codable, Sendable, Equatable {
    case status
    case keyboardToggle
    case setSleepDisabled(expected: Bool)
    case keepAwake(StayAwake, DurationChoice)
    case endHold(UUID)
    case launch(plan: UUID, index: Int)
    case setLogin(plan: UUID, enabled: Bool)
    case restoreNetwork(plan: UUID)
    case refresh
}

package struct ClipPreview: Codable, Sendable, Equatable, Identifiable {
    package let id: UUID
    package let label: String
    package let count: Int

    package init(id: UUID, label: String, count: Int) {
        self.id = id
        self.label = label
        self.count = count
    }
}

package struct ClipboardReading: Sendable, Codable, Equatable {
    package enum Mode: String, Codable, Sendable { case off, requesting, active, restricted, paused }
    package var mode: Mode = .off
    package var recent: [ClipPreview] = []
    package var count = 0
    package var generation: UInt64 = 0
    package var fileResult: ServiceResult = .idle
    package init() {}
}

package enum ClipboardAction: Codable, Equatable, Sendable {
    case history
    case remember(Bool)
    case restore(UUID)
    case forget(UUID)
    case clear(generation: UInt64)
    case files([String])
    /// Launcher text: a calculator result or a terminal command. Input writes it.
    case copy(String)
    /// The launcher holds the keys without activating the bar, so key rules match the bar.
    case launcher(open: Bool)
    case status
}

extension PowerReading {
    package var batteryLine: String {
        var fields: [String] = []
        if let percent { fields.append("\(percent)%") }
        switch supply {
        case .adapter: fields.append(charging == true ? "Charging" : "Plugged in")
        case .battery: fields.append("Battery power")
        case .unknown: fields.append("Power source unknown")
        }
        if let adapterWatts { fields.append("\(adapterWatts) W") }
        if let lidClosed { fields.append(lidClosed ? "Lid closed" : "Lid open") }
        return fields.joined(separator: "  ·  ")
    }

    package var summary: String {
        switch state {
        case .checking: "Checking power…"
        case .unmanaged: "Unmanaged by this profile"
        case .normal: "Normal sleep"
        case .unconfirmed: "Couldn’t confirm sleep policy"
        case .held: displayHeld ? "Mac and display awake" : "Mac awake, display can sleep"
        }
    }

    package func timer(at now: UInt64) -> String {
        guard let hold else { return "No timer" }
        let label = hold.kind == .system ? "Mac" : "Mac and display"
        guard let deadline = hold.deadline else { return "\(label)  ·  Until stopped" }
        guard now < deadline else { return "Timer ended" }
        let minutes = (deadline - now + 59_999_999_999) / 60_000_000_000
        return "\(label)  ·  \(minutes) min left"
    }

    package func fresh(at now: UInt64) -> Bool {
        sampled > 0 && now >= sampled && now - sampled <= 15_000_000_000
    }
}
