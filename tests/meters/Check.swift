import Foundation
import SystemMeters

struct Failure: Error, CustomStringConvertible {
    let description: String
}

func check(_ pass: @autoclosure () throws -> Bool, _ reason: String) throws {
    if try !pass() { throw Failure(description: reason) }
}

@main
enum MeterChecks {
    static func main() {
        do { try run() }
        catch {
            FileHandle.standardError.write(Data("FAIL · \(error)\n".utf8))
            exit(1)
        }
    }

    static func run() throws {
        try counters()
        try labels()
        try bar()
        try runtime()
        try transport()
        print("PASS · five meters, CPU wrap, pressure, shared storage, adapter, time zones and color thresholds")
    }

    static func counters() throws {
        let prior = CPUTicks(user: 100, system: 100, idle: 500, nice: 0)
        let next = CPUTicks(user: 144, system: 106, idle: 545, nice: 5)
        try check(next.busy(since: prior) == 55, "busy fraction across all states")
        try check(prior.busy(since: next) == nil && prior.busy(since: prior) == nil, "reset or no ticks")
        let wrap = CPUTicks(user: UInt32.max - 1, system: 0, idle: 9, nice: 0)
        try check(CPUTicks(user: 2, system: 0, idle: 10, nice: 0).busy(since: wrap) == 80, "counter wrap")
        try check(MemoryUse(freePercent: 101, physicalBytes: 1024) == nil, "invalid pressure")
        try check(MemoryUse(freePercent: -1, physicalBytes: 1024) == nil, "missing pressure")
        try check(MemoryUse(freePercent: 90, physicalBytes: 0) == nil, "missing RAM")
        try check(StartupDisk(capacity: 0, available: 0, blockSize: 1) == nil, "empty disk")
        try check(StartupDisk(capacity: 10, available: 11, blockSize: 1) == nil, "inconsistent free space")
        try check(StartupDisk(capacity: .max, available: 0, blockSize: 512) == nil, "size overflow")
    }

    static func labels() throws {
        func expect(_ label: Label, _ text: String, _ color: Tint) throws {
            try check(label.text == text && label.color == color, "expected \(text), \(color), got \(label)")
        }
        for (percent, color) in [(0, Tint.yellow), (74, .yellow), (75, .peach), (89, .peach), (90, .red), (100, .red)] {
            try expect(.cpu(percent), "CPU \(percent)%", color)
        }
        try expect(.cpu(nil), "CPU N/A", .red)
        try expect(.cpu(101), "CPU N/A", .red)
        for (used, gib, color) in [(0, "0.0", Tint.green), (49, "7.8", .green), (50, "8.0", .yellow),
                                    (64, "10.2", .yellow), (65, "10.4", .peach), (74, "11.8", .peach),
                                    (75, "12.0", .maroon), (89, "14.2", .maroon), (90, "14.4", .red), (100, "16.0", .red)] {
            let reading = MemoryUse(freePercent: 100 - used, physicalBytes: 16 << 30)
            try expect(.memory(reading), "RAM \(gib)G \(used)%", color)
        }
        try expect(.memory(nil), "RAM N/A", .red)
        let apfs = StartupDisk(capacity: 200_000_000, available: 75_123_456, blockSize: 4096)
        try expect(.disk(apfs), "DISK 307G 62%", .subtext)
        for (free, color) in [(16, Tint.subtext), (15, .peach), (6, .peach), (5, .red), (0, .red)] {
            let disk = StartupDisk(capacity: 100, available: UInt64(free), blockSize: 1_000_000_000)
            try expect(.disk(disk), "DISK \(free)G \(100 - free)%", color)
        }
        try expect(.disk(nil), "DISK N/A", .red)
        try expect(.battery(nil), "BAT N/A", .dim)
        try expect(.battery(Battery(current: 101, maximum: 100, supply: .adapter, charging: nil, watts: -1)),
                   "--W 󱐋 --%", .green)
        try expect(.battery(Battery(current: 480, maximum: 600, supply: .adapter, charging: false, watts: 90)),
                   "90W 󱐋 80%", .green)
        try expect(.battery(Battery(current: 9, maximum: 100, supply: .adapter, charging: true, watts: nil)),
                   "--W 󱐋 9%", .green)
        for (charge, tint) in [(0, Tint.red), (15, .red), (16, .peach), (30, .peach), (31, .green), (100, .green)] {
            let battery = Battery(current: charge, maximum: 100, supply: .internalBattery, charging: false, watts: 75)
            try expect(.battery(battery), "BAT \(charge)%", tint)
            try check(battery.adapterWatts == nil, "retained wattage on battery")
        }
        let zero = Date(timeIntervalSince1970: 0)
        try expect(.clock(zero, zone: .gmt), "Thu Jan 01  12:00 AM", .lavender)
        try expect(.clock(zero.addingTimeInterval(43_200), zone: .gmt), "Thu Jan 01  12:00 PM", .lavender)
        try expect(.clock(zero, zone: TimeZone(secondsFromGMT: -28_800)!), "Wed Dec 31  04:00 PM", .lavender)
    }
}
