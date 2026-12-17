import BarChild
import BarHardware
import Darwin
import Foundation
import IOKit
import IOKit.pwr_mgt
import SuiteLink
import SuiteModel
import Synchronization

package enum AssertionState { case active, absent, other, unknown }

package protocol PowerDriver: Sendable {
    func create(_ kind: StayAwake, seconds: Double) -> UInt32?
    func inspect(_ id: UInt32, _ kind: StayAwake) -> AssertionState
    func release(_ id: UInt32) -> Bool
}

/// The IDs belong to this process. No PID search, launchd job or third-party
/// assertion is ever used to infer ownership. An unknown observation never
/// authorizes replacing an ID or removing a persistent hold.
package struct AssertionPolicy: Sendable {
    private struct Owned: Sendable {
        var id: UInt32
        var deadline: UInt64?
        var persistent: Bool
    }
    private var leases: [StayAwake: Owned] = [:]
    private var retry: [StayAwake: UInt64] = [:]
    private var attempts: UInt64 = 0
    private var checks: UInt64 = 0

    package init() {}

    package mutating func reconcile(_ raw: PowerReading, hold: Hold?, at now: UInt64,
                                    using driver: any PowerDriver) -> PowerReading {
        var reading = raw
        reading.sampled = now
        reading.hold = hold.flatMap { $0.expired(now) ? nil : $0 }
        checks &+= 1
        var certain = raw.disabled != nil
        for kind in StayAwake.allCases {
            let timed = reading.hold.map { kind == .system || $0.kind == .display } == true
            let persistent = raw.disabled == true
            let desired = persistent || timed
            let deadline = persistent ? nil : reading.hold?.deadline
            var held = false
            if var old = leases[kind] {
                switch driver.inspect(old.id, kind) {
                case .absent:
                    leases[kind] = nil
                case .other:
                    // The same numeric ID now describes a different assertion.
                    leases[kind] = nil
                    certain = false
                    continue
                case .unknown:
                    certain = false
                    continue
                case .active:
                    if raw.disabled == nil && old.persistent {
                        held = true
                    } else if !desired || old.deadline != deadline {
                        guard driver.release(old.id) else { certain = false; continue }
                        leases[kind] = nil
                    } else {
                        old.persistent = persistent
                        leases[kind] = old
                        held = true
                    }
                }
            }
            if desired && !held {
                guard now >= (retry[kind] ?? 0) else { certain = false; continue }
                attempts &+= 1
                retry[kind] = now + 15_000_000_000
                let seconds = deadline.map { Double($0 - now) / 1e9 } ?? 0
                guard let id = driver.create(kind, seconds: seconds) else { certain = false; continue }
                leases[kind] = Owned(id: id, deadline: deadline, persistent: persistent)
                held = driver.inspect(id, kind) == .active
                if !held { certain = false }
            }
            if held || !desired { retry[kind] = nil }
            if kind == .system { reading.systemHeld = held } else { reading.displayHeld = held }
        }
        reading.checks = checks
        reading.attempts = attempts
        reading.state = certain ? (reading.systemHeld ? .held : .normal) : .unconfirmed
        return reading
    }

    package mutating func finish(using driver: any PowerDriver) {
        for (kind, lease) in leases where driver.inspect(lease.id, kind) == .active {
            _ = driver.release(lease.id)
        }
        leases.removeAll()
    }
}

package struct IOKitPower: PowerDriver {
    package init() {}
    private func type(_ kind: StayAwake) -> String {
        kind == .display ? "PreventUserIdleDisplaySleep" : "PreventUserIdleSystemSleep"
    }

    private func name(_ kind: StayAwake) -> String { "Halcyon Power · " + kind.rawValue }

    package func create(_ kind: StayAwake, seconds: Double) -> UInt32? {
        var token: IOPMAssertionID = 0
        let result = IOPMAssertionCreateWithDescription(type(kind) as CFString, name(kind) as CFString,
            nil, nil, nil, seconds, "TimeoutActionRelease" as CFString, &token)
        return result == kIOReturnSuccess ? token : nil
    }

    package func inspect(_ id: UInt32, _ kind: StayAwake) -> AssertionState {
        guard let properties = IOPMAssertionCopyProperties(id)?.takeRetainedValue() as? [String: Any] else {
            // A missing property dictionary can also mean the service is
            // unavailable. Confirm disappearance before allocating another ID.
            var data: Unmanaged<CFDictionary>?
            guard IOPMCopyAssertionsByProcess(&data) == kIOReturnSuccess,
                  let byPID = data?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return .unknown }
            let owned = byPID[NSNumber(value: getpid())] ?? []
            return owned.contains { $0["AssertName"] as? String == name(kind) } ? .unknown : .absent
        }
        guard properties["AssertName"] as? String == name(kind),
              properties["AssertType"] as? String == type(kind) else { return .other }
        guard let level = properties["AssertLevel"] as? Int, level > 0 else { return .unknown }
        return .active
    }

    package func release(_ id: UInt32) -> Bool { IOPMAssertionRelease(id) == kIOReturnSuccess }
}

/// Only a login bar uses this driver. The feed serializes sampling and
/// coalesces refreshes. Teardown fences any last in-flight sample.
package final class NativePower: Sendable {
    private let policy = Mutex<AssertionPolicy?>(AssertionPolicy())
    package init() {}

    package func sample(hold: Hold?) -> PowerReading {
        var reading = PowerReading()
        reading.disabled = Hardware.sleepDisabled()
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        if root != 0 {
            defer { IOObjectRelease(root) }
            reading.lidClosed = IORegistryEntryCreateCFProperty(root, "AppleClamshellState" as CFString,
                                                                kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool
        }
        return policy.withLock {
            $0?.reconcile(reading, hold: hold, at: PacketIO.now, using: IOKitPower()) ?? PowerReading()
        }
    }

    package func stop() {
        policy.withLock {
            $0?.finish(using: IOKitPower())
            $0 = nil
        }
    }

    /// This is the only privileged transition. Only an explicit click or
    /// chord may enter. No interpolation of profile or IPC strings.
    package static func setSleepDisabled(expected: Bool) -> ServiceResult {
        guard Hardware.sleepDisabled() == expected else { return .changed }
        let instruction = expected
            ? #"do shell script "/usr/bin/pmset -a disablesleep 0" with administrator privileges"#
            : #"do shell script "/usr/bin/pmset -a disablesleep 1" with administrator privileges"#
        let reply = try? BarChild.capture("/usr/bin/osascript", ["-e", instruction],
                                           timeout: 120_000_000_000, limit: 4096)
        guard let actual = Hardware.sleepDisabled() else { return .unconfirmed }
        if actual != expected { return .confirmed }
        return reply == nil ? .refused : .unconfirmed
    }
}
