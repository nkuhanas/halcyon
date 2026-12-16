// Opt-in, read-only. Sample the two live bar processes independently of the
// heartbeat, which is phase-aligned with drawing. Never invoke a bar command.
import Darwin
import Foundation

private struct Peak: Encodable {
    let p50, p95, p99, max: UInt64

    init(_ values: [UInt64]) {
        let sorted = values.sorted()
        func rank(_ percent: Int) -> UInt64 { sorted[(sorted.count * percent - 1) / 100] }
        p50 = rank(50)
        p95 = rank(95)
        p99 = rank(99)
        max = rank(100)
    }
}

private struct Summary: Encodable {
    let samples: Int
    let elapsedSeconds: Double
    let combinedFootprintBytes, combinedResidentBytes: Peak
    let samplesAbove64MiB, longestConsecutiveAbove64MiB: Int
    let cpuPercentOfOneCore, reapedChildCPUPercentOfOneCore: Double
    let interruptWakeupsPerSecond, packageIdleWakeupsPerSecond: Double
}

private func fail() -> Never {
    FileHandle.standardError.write(Data("Expected the same two running Halcyon bar processes throughout.\n".utf8))
    exit(1)
}

private func identity(_ pid: pid_t) -> (path: String, parent: pid_t) {
    var info = proc_bsdinfo()
    let size = Int32(MemoryLayout.size(ofValue: info))
    var path = [CChar](repeating: 0, count: 4 * Int(PATH_MAX))
    guard pid > 1, proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_uid == getuid(),
          proc_pidpath(pid, &path, UInt32(path.count)) > 0, let parent = pid_t(exactly: info.pbi_ppid)
    else { fail() }
    let name = String(decoding: path.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    guard name.hasSuffix("/halcyon-bar") else { fail() }
    return (name, parent)
}

private func usage(_ pid: pid_t) -> rusage_info_v6 {
    var info = rusage_info_v6()
    let rc = withUnsafeMutablePointer(to: &info) { p in
        p.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V6, $0) }
    }
    guard rc == 0, info.ri_phys_footprint > 0, info.ri_proc_start_abstime > 0 else { fail() }
    return info
}

private func measure(_ pids: [pid_t]) -> Summary {
    let ids = pids.map(identity)
    guard ids[0].path == ids[1].path, ids[0].parent == pids[1] || ids[1].parent == pids[0] else { fail() }
    var scale = mach_timebase_info_data_t()
    guard mach_timebase_info(&scale) == KERN_SUCCESS, scale.denom != 0 else { fail() }
    let start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
    let initial = pids.map(usage)
    var current = initial
    var footprint = [UInt64](), rss = [UInt64]()
    var above = 0, longest = 0, run = 0
    for i in 0...720 {
        if i > 0 {
            usleep(250_000)
            current = pids.map(usage)
        }
        guard zip(initial, current).allSatisfy({ $0.ri_proc_start_abstime == $1.ri_proc_start_abstime }) else { fail() }
        let bytes = current.reduce(0) { $0 + $1.ri_phys_footprint }
        footprint.append(bytes)
        rss.append(current.reduce(0) { $0 + $1.ri_resident_size })
        if bytes > 64 * 1024 * 1024 {
            run += 1
            above += 1
            longest = max(run, longest)
        } else { run = 0 }
    }
    let seconds = Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start) / 1e9
    func rate(_ value: (rusage_info_v6) -> UInt64) -> Double {
        let difference = zip(initial, current).reduce(0.0) { total, pair in
            total + Double(value(pair.1)) - Double(value(pair.0))
        }
        return difference / seconds
    }
    let percent = Double(scale.numer) / Double(scale.denom) / 1e7
    return Summary(samples: footprint.count, elapsedSeconds: seconds, combinedFootprintBytes: Peak(footprint),
                   combinedResidentBytes: Peak(rss), samplesAbove64MiB: above, longestConsecutiveAbove64MiB: longest,
                   cpuPercentOfOneCore: rate { $0.ri_user_time + $0.ri_system_time } * percent,
                   reapedChildCPUPercentOfOneCore: rate { $0.ri_child_user_time + $0.ri_child_system_time } * percent,
                   interruptWakeupsPerSecond: rate { $0.ri_interrupt_wkups },
                   packageIdleWakeupsPerSecond: rate { $0.ri_pkg_idle_wkups })
}

guard CommandLine.arguments.count == 4, CommandLine.arguments[1] == "--live" else { exit(64) }
let pids = CommandLine.arguments.dropFirst(2).compactMap { pid_t($0) }
guard Set(pids).count == 2 else { exit(64) }
let encoder = JSONEncoder()
encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
print(String(decoding: try encoder.encode(measure(pids)), as: UTF8.self))
