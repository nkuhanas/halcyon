import Darwin
import Foundation

package struct Ranges: Codable, Equatable, Sendable {
    package let median, p95, max: UInt64
    init(_ values: [UInt64]) {
        let sorted = values.sorted()
        func at(_ percent: Int) -> UInt64 { sorted[(sorted.count * percent - 1) / 100] }
        median = at(50)
        p95 = at(95)
        max = at(100)
    }
}

// Timing only, with no application, window, command or key identifiers.
// Record the first 2,048 verified owner layouts and disclose truncation.
// Queue time includes work already running on the serial execution lane.
package struct OwnerCosts: Codable, Equatable, Sendable {
    package let count, omitted, withWrites: Int
    package let queueNS, verifiedNS: Ranges
    package let submittedNS: Ranges?
}

package struct OwnerTimings {
    private var queue = [UInt64]()
    private var submitted = [UInt64]()
    private var verified = [UInt64]()
    private var omitted = 0
    package init() {}

    package mutating func record(received: UInt64, started: UInt64, firstSubmission: UInt64?, committed: UInt64) {
        guard verified.count < 2_048, received <= started, started <= committed,
              firstSubmission.map({ (started...committed).contains($0) }) ?? true else {
            omitted += 1
            return
        }
        queue.append(started - received)
        if let firstSubmission { submitted.append(firstSubmission - received) }
        verified.append(committed - received)
    }

    package var report: OwnerCosts? {
        guard !verified.isEmpty else { return nil }
        return OwnerCosts(count: verified.count, omitted: omitted, withWrites: submitted.count,
                          queueNS: Ranges(queue), verifiedNS: Ranges(verified),
                          submittedNS: submitted.isEmpty ? nil : Ranges(submitted))
    }
}

struct Cost: Codable {
    let name: String
    let processes, samples: Int
    let elapsedMS: UInt64
    let cpuPercent, reapedCPUPercent, interruptsPerSecond, idleWakeupsPerSecond: Double
    let physicalBytes, residentBytes: Ranges
}

// Only known child processes or the pinned incumbent. No names, command
// lines, titles or OS identifiers leave this sampler.
final class Sampler {
    let name: String
    private let members: [Lifetime]
    private var begin: UInt64 = 0
    private var last: UInt64 = 0
    private var initial: Totals?
    private var final: Totals?
    private var physical = [UInt64](), resident = [UInt64]()
    private struct Totals {
        var cpu: UInt64 = 0, reaped: UInt64 = 0, interrupts: UInt64 = 0, wakeups: UInt64 = 0
        var footprint: UInt64 = 0, rss: UInt64 = 0
    }
    init?(_ name: String, _ ids: [pid_t]) {
        guard !ids.isEmpty, ids.count == Set(ids).count, let lives = try? ids.map(Lifetime.init) else { return nil }
        self.name = name
        members = lives
    }

    static func stream(of child: pid_t) -> pid_t? {
        var ids = [pid_t](repeating: 0, count: 8)
        let n = proc_listchildpids(child, &ids, Int32(ids.count * MemoryLayout<pid_t>.size))
        guard n == 1, let current = try? Lifetime(ids[0]),
              (try? current.executable().hasSuffix("/bin/aerospace")) == true else { return nil }
        return ids[0]
    }

    func read() {
        guard physical.count <= 2_400 else { return }
        var data = Totals()
        for life in members {
            var row = rusage_info_v6()
            let success = withUnsafeMutablePointer(to: &row) { pointer in
                pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(life.pid, RUSAGE_INFO_V6, $0)
                }
            }
            guard success == 0, row.ri_phys_footprint > 0, life.current else { return }
            data.cpu += row.ri_user_time + row.ri_system_time
            data.reaped += row.ri_child_user_time + row.ri_child_system_time
            data.interrupts += row.ri_interrupt_wkups
            data.wakeups += row.ri_pkg_idle_wkups
            data.footprint += row.ri_phys_footprint
            data.rss += row.ri_resident_size
        }
        let time = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        if initial == nil { initial = data; begin = time }
        final = data
        last = time
        physical.append(data.footprint)
        resident.append(data.rss)
    }

    func report() -> Cost? {
        var scale = mach_timebase_info_data_t()
        guard let a = initial, let b = final, physical.count > 1, begin < last,
              mach_timebase_info(&scale) == KERN_SUCCESS, scale.denom != 0 else { return nil }
        func delta(_ f: (Totals) -> UInt64) -> Double {
            Double(max(f(a), f(b)) - f(a)) / Double(last - begin)
        }
        let percent = 100.0 * Double(scale.numer) / Double(scale.denom)
        return Cost(name: name, processes: members.count, samples: physical.count, elapsedMS: (last - begin) / Clock.ms,
                    cpuPercent: delta { $0.cpu } * percent, reapedCPUPercent: delta { $0.reaped } * percent,
                    interruptsPerSecond: delta { $0.interrupts } * 1e9, idleWakeupsPerSecond: delta { $0.wakeups } * 1e9,
                    physicalBytes: Ranges(physical), residentBytes: Ranges(resident))
    }
}

func publish(_ result: some Encodable) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    let data = try encoder.encode(result)
    print(String(decoding: data, as: UTF8.self))
}
