import Darwin
import DesktopProfile

package struct PointerStatus: Codable, Sendable, Equatable {
    package enum State: String, Codable, Sendable {
        case offline, ambiguous, verified, unconfirmed, refused, paused
    }
    package enum Wheel: String, Codable, Sendable {
        case inactive, ready, needsAccess, unsupported, interrupted, paused, conflict, unavailable
    }
    package let pid: pid_t
    package let birth: UInt64
    package let profile, settings: String
    package let states: [State]
    package let wheel: Wheel
    package let reversed, passed, interruptions: UInt64

    package init(profile: String, settings: String, states: [State], wheel: Wheel,
                 reversed: UInt64 = 0, passed: UInt64 = 0, interruptions: UInt64 = 0) {
        pid = getpid()
        birth = Self.birth(of: pid)
        self.profile = profile
        self.settings = settings
        self.states = states
        self.wheel = wheel
        self.reversed = reversed
        self.passed = passed
        self.interruptions = interruptions
    }

    package static func birth(of pid: pid_t) -> UInt64 {
        var process = proc_bsdinfo()
        let count = Int32(MemoryLayout.size(ofValue: process))
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &process, count) == count, process.pbi_uid == getuid()
        else { return 0 }
        return process.pbi_start_tvsec * 1_000_000 + process.pbi_start_tvusec
    }
}

package struct PointerAttachment: Hashable, Sendable {
    package let device: PointerDevice
    package let service: UInt64

    package init(_ device: PointerDevice, service: UInt64) {
        self.device = device
        self.service = service
    }
}

package enum PointerProperty: CaseIterable, Sendable, Hashable {
    case linear, resolution, mouseAcceleration, trackpadAcceleration
}

package protocol PointerPort {
    func read(_ property: PointerProperty, on target: PointerAttachment) -> Int32?
    func write(_ property: PointerProperty, _ value: Int32, on target: PointerAttachment) -> Bool
}

/// Caller holds a generation of the service inventory. Properties go to that
/// exact service object. The scroll routing map is rebuilt, never patched.
package struct PointerPolicy: Sendable, Equatable {
    package private(set) var states: [PointerStatus.State] = []
    package private(set) var reverse = Set<UInt64>()

    package init(preferences: PointerPreferences, inventory: [PointerAttachment],
                 port: some PointerPort, current: () -> Bool) {
        let services = Dictionary(grouping: inventory, by: \.service)
        let devices = Dictionary(grouping: inventory, by: \.device)
        for (rule, tuning) in zip(preferences.defaults, preferences.values) {
            guard let matches = devices[rule.device] else { states.append(.offline); continue }
            guard matches.count == 1, let target = matches.first, target.service != 0,
                  services[target.service]?.count == 1 else { states.append(.ambiguous); continue }
            let state = Self.reconcile(target, tuning, port, current)
            states.append(state)
            if current(), tuning.reverseVertical, target.device.kind != .builtInTrackpad {
                reverse.insert(target.service)
            }
        }
        if !current() {
            reverse.removeAll()
            states = preferences.defaults.map { _ in .paused }
        }
    }

    private static func reconcile(_ target: PointerAttachment, _ tuning: PointerTuning,
                                  _ port: some PointerPort, _ current: () -> Bool) -> PointerStatus.State {
        var goal: [(PointerProperty, Int32)] = []
        if target.device.kind == .builtInTrackpad {
            goal.append((.trackpadAcceleration, tuning.accelerationFixed))
        } else if let resolution = tuning.resolutionFixed {
            // macOS linear scaling bypasses the custom resolution. Only
            // change that switch on a mouse which exposes the property.
            if port.read(.linear, on: target) != nil { goal.append((.linear, 0)) }
            goal += [(.resolution, resolution), (.mouseAcceleration, tuning.accelerationFixed)]
        } else { return .refused }
        var refresh = false
        for (property, value) in goal {
            let same = port.read(property, on: target) == value
            guard !same || (refresh && property == .mouseAcceleration) else { continue }
            guard current() else { return .paused }
            // Resolution takes effect when acceleration is set afterwards.
            guard port.write(property, value, on: target) else { return .refused }
            refresh = true
        }
        guard current() else { return .paused }
        return goal.allSatisfy { port.read($0.0, on: target) == $0.1 } ? .verified : .unconfirmed
    }
}
