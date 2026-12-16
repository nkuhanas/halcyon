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

struct Cost: Encodable {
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

struct Exercise: Encodable {
    struct Step: Encodable {
        let name: ProofStep
        let writes: Int
        let microseconds: UInt64
    }
    let kind: TrialKind
    var screens = 0
    var joined = 0
    var shortcuts = 0
    var changes = 0
    var committed = 0
    var offMS: UInt64 = 0
    var resumeMS: UInt64 = 0
    var steps: [Step] = []
    var sameFront = false
    var sameHomes = false
    var freshTable = false
    var matchedFrames = 0
    var restored = false
    var costs: [Cost] = []
    var input: OwnerCosts?
    var observedStream: Bool?
    var cleanup: ReturnReport?
    var visibleSplits: Int?
    var interrupted: Bool?
    var writerIssue: TrialError?
    var launches: LaunchCounts?
    var endedBy: EndReason?
    var tiling: TilingCosts?
    var hover: HoverCosts.Summary?
    var sameMembership, sameVisibility, sameSelectedSlot: Bool?

    mutating func record(_ receipt: WriterReceipt) {
        if kind == .desktop { observedStream = receipt.stream }
        input = receipt.input
        changes = receipt.writes
        committed = receipt.frames
        visibleSplits = receipt.visibleSplits
        cleanup = receipt.cleanup
        interrupted = receipt.interrupted
        writerIssue = receipt.issue
        launches = receipt.launches
        endedBy = receipt.endedBy
        tiling = receipt.tiling
        hover = receipt.hover
    }

    func showSummary() {
        if let launches, launches.requested > 0 {
            print("App requests · \(launches.requested) sent · \(launches.started) process matches · \(launches.placed) windows placed")
        }
        if let waiting = launches?.awaiting {
            let detail: String = switch waiting {
            case .process: "application process"
            case .surface: "first window"
            case .accessibleWindow: "matching accessible window"
            case .stableFrame: "stable window geometry"
            case .placement: "verified placement"
            }
            print("Pending launch · waiting for \(detail)")
        }
        if let visibleSplits, visibleSplits > 0 { print("\(visibleSplits) visible dwindle splits verified") }
        if let tiling, let total = tiling.receiptToVerifiedNS, let tile = tiling.candidateToVerifiedNS {
            print(String(format: "Dwindle median · %.2f ms from request · %.2f ms from first sight of window",
                         Double(total.median) / 1e6, Double(tile.median) / 1e6))
        }
        if let reflow = tiling?.missingToReflowNS {
            print(String(format: "Reflow median · %.2f ms from first missing window", Double(reflow.median) / 1e6))
        }
        if let hover {
            var line = "Hover · \(hover.verified + hover.omitted) focused · \(hover.unconfirmed) unconfirmed · \(hover.withheld) withheld"
            if let sample = hover.entryToFocusNS {
                line += String(format: " · %.2f ms median from entry", Double(sample.median) / 1e6)
            }
            print(line)
        }
        if let cleanup, cleanup.targets > 0 {
            let reason = cleanup.firstIssue.map { " · \($0.rawValue)" } ?? ""
            print("Before return · \(cleanup.verified)/\(cleanup.targets) frames confirmed · \(cleanup.settledLate) settled late\(reason)")
        }
        if let input {
            let ms = Double(input.verifiedNS.median) / 1e6
            let delay = Double(input.queueNS.median) / 1e6
            print(String(format: "%d owner layouts · %.2f ms median through readback · %.2f ms median in queue",
                         input.count, ms, delay))
            if input.omitted > 0 { print("\(input.omitted) additional layouts outside the timing sample") }
        }
        if let cost = costs.first(where: { $0.name == "guard-and-writer" }) {
            print(String(format: "Halcyon WM + guard · %.2f%% CPU · %.2f MiB median physical memory",
                         cost.cpuPercent, Double(cost.physicalBytes.median) / 1_048_576))
        }
    }
    var passed: Bool {
        guard restored, shortcuts == 56, committed > 0, writerIssue == nil,
              cleanup?.complete == true, interrupted == false else { return false }
        return kind == .desktop || (sameFront && sameHomes && freshTable && matchedFrames == joined &&
            steps.map(\.name) == ProofStep.allCases && changes == steps.reduce(0) { $0 + $1.writes })
    }
}

func publish(_ result: some Encodable) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    let data = try encoder.encode(result)
    print(String(decoding: data, as: UTF8.self))
}
