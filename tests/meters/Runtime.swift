import BarTrial
import Darwin
import Foundation
import SystemMeters

extension MeterChecks {
    static func runtime() throws {
        let lease = Trial(id: UUID(), end: 100)
        try check(lease.live(at: 99) && !lease.live(at: 100), "expiry must be exclusive")
        try check(!Trial(id: UUID(), end: .max).live(at: 1), "unbounded lease")
        var schedule = Pulse(lease)
        let second: UInt64 = 1_000_000_000
        var disks: [Int] = [], batteries: [Int] = []
        for time in stride(from: 0, through: 60, by: 2) {
            let due = schedule.due(at: UInt64(time) * second, event: "routine", minuteSeconds: time % 60)
            try check(due.contains(.cpu) && due.contains(.memory), "lost a fast meter")
            if due.contains(.disk) { disks.append(time) }
            if due.contains(.battery) { batteries.append(time) }
            try check(due.contains(.clock) == (time % 30 == 0), "clock cadence")
        }
        try check(disks == [0, 6, 10, 16, 20, 26, 30, 36, 40, 46, 50, 56, 60], "disk drift")
        try check(batteries == [0, 30, 60], "power drift")
        try check(schedule.due(at: 61 * second, event: "power_source_change", minuteSeconds: 1).contains(.battery),
                  "plug event")
        try check(schedule.due(at: 62 * second, event: "system_woke", minuteSeconds: 59) == Set(Meter.allCases),
                  "wake refresh")
        try check(schedule.due(at: 64 * second, event: "routine", minuteSeconds: 1).contains(.clock), "minute boundary")
        for data in [Data(), Data("{}".utf8), Data("[{\"name\":\"cpu\"}]".utf8), Data("[]{}".utf8),
                     Data(repeating: 123, count: 64), Data(repeating: 32, count: 65_537)] {
            do {
                _ = try Replies.decode(data, expecting: [.cpu])
                throw Failure(description: "accepted malformed frame")
            } catch BarError.invalid {}
        }

        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let path = temporary.appendingPathComponent("state")
        let profile = try Profile(home: "/Users/test", directory: path.path)
        do {
            let slot = try TrialStorage(profile, waiting: false)
            try check(!schedule.armed, "unconfirmed script can publish")
            schedule.armed = true
            try slot.write(schedule)
            try check(slot.read()?.trial == lease, "missing state")
            do {
                _ = try TrialStorage(profile, waiting: false)
                throw Failure(description: "concurrent writer")
            } catch BarError.busy {}
            let retired = Trial(id: UUID(), end: 100)
            slot.disarm(retired)
            try check(slot.read()?.armed == true, "stale callback disarmed a later enrollment")
            slot.disarm(lease)
            try check(slot.read()?.armed == false, "interrupted stop allowed more publication")
            slot.forget(retired)
            try check(slot.read()?.trial == lease, "old callback cleared new cache")
        }
        do {
            let slot = try TrialStorage(profile, waiting: false)
            try check(slot.read()?.trial == lease && slot.read()?.armed == false, "interrupted stop lost its fence")
            slot.forget(lease)
            try check(slot.read() == nil, "retained state")
        }
        let cache = path.appendingPathComponent("pulse")
        let decoy = temporary.appendingPathComponent("unrelated")
        let text = Data("unchanged".utf8)
        try text.write(to: decoy)
        try FileManager.default.removeItem(at: cache)
        try FileManager.default.createSymbolicLink(at: cache, withDestinationURL: decoy)
        do {
            _ = try TrialStorage(profile, waiting: false)
            throw Failure(description: "followed linked cache")
        } catch BarError.storage {}
        try check(try Data(contentsOf: decoy) == text, "touched decoy")
        print("PASS · single writer, capped frames, event schedules, temporary state and symlink refusal")
    }
}
