import Darwin
import Foundation
import SystemMeters

// Store the minimum needed between two bar callbacks. No process or window
// identifiers, label text, absolute date, history, or copy of an old script.
package struct Pulse: Codable, Sendable {
    package let trial: Trial
    // Start disarmed. A callback left by an interrupted takeover must only
    // restore its own fields. Arm after reading the entire new profile back.
    package var armed = false
    package var count: UInt64 = 0
    package var sampled: UInt64 = 0
    package var ticks: CPUTicks?
    var nextDisk: UInt64 = 0
    var nextPower: UInt64 = 0
    var nextClock: UInt64 = 0

    package init(_ trial: Trial) { self.trial = trial }

    private static let second: UInt64 = 1_000_000_000

    // One bar callback serves all five fields. A 5 s disk deadline on a 2 s
    // driver alternates 6 s and 4 s rather than drifting two seconds at a time.
    package mutating func due(at now: UInt64, event: String, minuteSeconds: Int) -> Set<Meter> {
        let wake = event == "system_woke" || event == "forced"
        var due: Set<Meter> = [.cpu, .memory]
        if wake || now >= nextDisk {
            due.insert(.disk)
            let cadence = 5 * Self.second
            let prior = nextDisk
            nextDisk = !wake && prior > 0 && now - prior < cadence ? prior + cadence : now + cadence
        }
        if wake || now >= nextPower || event == "power_source_change" {
            due.insert(.battery)
            nextPower = now + 30 * Self.second
        }
        if wake || now >= nextClock {
            due.insert(.clock)
            nextClock = now + UInt64(min(30, max(1, 60 - minuteSeconds))) * Self.second
        }
        return due
    }

    package mutating func sample(event: String) -> [Meter: Label] {
        var now = SketchyBar.now
        if ticks == nil || sampled > now || now - sampled > 8 * Self.second || event == "system_woke" {
            ticks = Sensors.cpu()
            usleep(200_000)
            now = SketchyBar.now
        }
        let end = Sensors.cpu()
        let busy = ticks.flatMap { prior in end?.busy(since: prior) }
        ticks = end
        sampled = now
        let date = Date()
        let seconds = Int(date.timeIntervalSince1970.truncatingRemainder(dividingBy: 60))
        let requested = due(at: now, event: event, minuteSeconds: seconds)
        var labels: [Meter: Label] = [.cpu: .cpu(busy), .memory: .memory(Sensors.memory())]
        if requested.contains(.disk) { labels[.disk] = .disk(Sensors.disk()) }
        if requested.contains(.battery) { labels[.battery] = .battery(Sensors.battery()) }
        if requested.contains(.clock) { labels[.clock] = .clock(date, zone: .current) }
        return labels
    }
}
