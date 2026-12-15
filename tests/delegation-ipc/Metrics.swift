import Darwin
import Foundation
import LocalSystem
import OfflineMetrics

// Nanosecond, process-comparable samples. LocalSystem.monotonic remains
// the deadline clock. It has coarser resolution on the reference Mac.
@inline(__always) func sampleTime() -> UInt64 { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) }

struct Distribution: Codable {
    let count: Int
    let p50, p95, p99, max: UInt64

    init(_ samples: [UInt64]) {
        let sorted = samples.sorted()
        func rank(_ percent: Int) -> UInt64 {
            sorted.isEmpty ? 0 : sorted[(sorted.count * percent + 99) / 100 - 1]
        }
        count = samples.count
        p50 = rank(50)
        p95 = rank(95)
        p99 = rank(99)
        max = rank(100)
    }
}

struct Summary: Codable {
    let times: [String: Distribution]
    let highWaterBytes, highWaterPeers, droppedSuffixes, cacheHits, skippedSamples: Int
    let offered, admitted, denied, duplicate, verified, cancelled, unknown, unresolved: Int
}

// Bounded observations for warm release qualification. Broker timestamps use
// the same monotonic host clock as the trusted test drivers. Never use them
// as deadlines or authentication inputs.
struct Measurements {
    var times: [String: [UInt64]] = [:]
    var highWaterBytes = 0
    var highWaterPeers = 0
    var droppedSuffixes = 0
    var cacheHits = 0
    var skippedSamples = 0

    mutating func add(_ label: String, _ sample: UInt64) {
        guard times[label, default: []].count < 65_536 else {
            skippedSamples += 1
            return
        }
        times[label, default: []].append(sample)
    }
}

struct Cohort: Codable {
    let processes: Int
    let cpuNs, interrupts, packageWakeups, energyNJ: UInt64
    let residentBytes, physicalBytes, sumLifetimePeakBytes: UInt64

    init(_ before: [TaskSample], _ after: [TaskSample]) throws {
        try expect(!after.isEmpty && before.count == after.count, "missing participant")
        processes = after.count
        func delta(_ key: KeyPath<TaskSample, UInt64>) throws -> UInt64 {
            try zip(before, after).reduce(0) { sum, pair in
                let old = pair.0[keyPath: key]
                let new = pair.1[keyPath: key]
                try expect(new >= old, "counter regression")
                return sum + (new - old)
            }
        }
        cpuNs = try delta(\.cpuNs)
        interrupts = try delta(\.interrupts)
        packageWakeups = try delta(\.packageWakeups)
        energyNJ = try delta(\.energyNJ)
        residentBytes = after.reduce(0) { $0 + $1.residentBytes }
        physicalBytes = after.reduce(0) { $0 + $1.physicalBytes }
        sumLifetimePeakBytes = after.reduce(0) { $0 + $1.maxPhysicalBytes }
    }
}
