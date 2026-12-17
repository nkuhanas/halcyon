import Foundation
import MachineServices
import SuiteModel
import Synchronization

final class FakePower: PowerDriver {
    struct State {
        var issued: [UInt32: (StayAwake, Double)] = [:]
        var released: [UInt32] = []
        var failed = false
        var override: AssertionState?
        var next: UInt32 = 1
    }
    let values = Mutex(State())
    func create(_ kind: StayAwake, seconds: Double) -> UInt32? {
        values.withLock { s in
            guard !s.failed else { return nil }
            let id = s.next
            s.next += 1
            s.issued[id] = (kind, seconds)
            return id
        }
    }

    func inspect(_ id: UInt32, _ kind: StayAwake) -> AssertionState {
        values.withLock { s in
            if let other = s.override { return other }
            guard let saved = s.issued[id] else { return .absent }
            return saved.0 == kind ? .active : .other
        }
    }

    func release(_ id: UInt32) -> Bool {
        values.withLock { s in
            guard s.issued.removeValue(forKey: id) != nil else { return false }
            s.released.append(id)
            return true
        }
    }
}

extension ServiceChecks {
    static func checkPower() throws {
        let driver = FakePower()
        var policy = AssertionPolicy()
        var observed = PowerReading()
        var hold: Hold?
        var now: UInt64 = 0
        func step(_ disabled: Bool?) -> PowerReading {
            observed.disabled = disabled
            return policy.reconcile(observed, hold: hold, at: now, using: driver)
        }

        try check(step(nil).state == .unconfirmed && step(false).state == .normal, "unknown and default")
        try check(step(true).displayHeld && step(true).systemHeld, "sleep policy")
        for _ in 0..<300 {
            now += 5_000_000_000
            try check(step(true).attempts == 2, "reused assertions")
        }
        try check(step(nil).state == .unconfirmed && step(nil).systemHeld, "missing policy is not permission")
        _ = driver.values.withLock { $0.issued.removeValue(forKey: 1) }
        try check(step(true).attempts == 3, "lost assertion")
        driver.values.withLock { $0.override = .unknown }
        try check(step(false).state == .unconfirmed && driver.values.withLock { $0.released.isEmpty }, "unknown owner")
        driver.values.withLock { $0.override = nil }
        try check(step(false).state == .normal, "reset")
        hold = Hold(kind: .system, duration: .quarterHour, now: now)
        let started = step(false)
        try check(started.systemHeld && !started.displayHeld, "allow idle display")
        try check(driver.values.withLock { $0.issued.values.first?.1 == 900 }, "kernel timeout")
        now += 900_000_000_000
        try check(step(false).hold == nil && driver.values.withLock { $0.issued.isEmpty }, "equality")
        hold = Hold(kind: .display, duration: .hour, now: now)
        try check(step(false).displayHeld && step(true).displayHeld, "promote to persistent policy")
        try check(driver.values.withLock { $0.issued.values.allSatisfy { $0.1 == 0 } }, "persistent timeout")
        now += 300_000_000_000
        _ = step(false)
        try check(driver.values.withLock { $0.issued.values.allSatisfy { $0.1 == 3300 } }, "remaining time")
        hold = nil
        _ = step(false)
        driver.values.withLock { $0.failed = true }
        let failed = step(true)
        try check(failed.state == .unconfirmed && step(true).attempts == failed.attempts, "bounded retries")
        now += 15_000_000_000
        driver.values.withLock { $0.failed = false; $0.override = .unknown }
        try check(step(true).state == .unconfirmed, "creation is not readback")
        driver.values.withLock { $0.override = .other }
        let releases = driver.values.withLock { $0.released.count }
        _ = step(false)
        try check(driver.values.withLock { $0.released.count == releases }, "reused ID")
        driver.values.withLock { $0.override = nil; $0.issued.removeAll() }
        now += 15_000_000_000
        hold = Hold(kind: .display, duration: .untilStopped, now: now)
        try check(step(false).state == .held, "indefinite timer")
        policy.finish(using: driver)
        try check(driver.values.withLock { $0.issued.isEmpty }, "shutdown")
        print("PASS · power policy, timers, expiry, assertion readback, missing and reused IDs, teardown")
    }
}

extension ServiceChecks {
    /// Explicitly requested, process-local idle hold only. No display wake,
    /// clamshell change, pmset, login actions or assertion owned by others.
    static func inspectLease() throws {
        let driver = IOKitPower()
        let start = DispatchTime.now().uptimeNanoseconds
        guard let token = driver.create(.system, seconds: 2) else { throw ServiceFailure(reason: "IOPM create") }
        defer { if driver.inspect(token, .system) == .active { _ = driver.release(token) } }
        try check(driver.inspect(token, .system) == .active, "IOPM initial readback")
        try check(driver.inspect(token, .display) == .other, "IOPM kind fence")
        for _ in 0..<80 {
            usleep(50_000)
            if driver.inspect(token, .system) == .absent {
                let ms = (DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
                try check(ms >= 1_000, "unexpected early expiry")
                print("PASS · one private idle assertion · active, kind checked, absent after \(ms) ms")
                return
            }
        }
        throw ServiceFailure(reason: "IOPM automatic expiry or readback")
    }
}
