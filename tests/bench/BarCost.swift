// Opt-in, read-only. Sample independently of the pre-draw heartbeat.
// --live retains the two-process D27 workload. --cohort adds a matched
// comparison of both sides of the D28 migration. --desktop also measures
// the actual WM, bar and retained standby processes in the same samples.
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
    FileHandle.standardError.write(Data("The expected group of bar processes changed or could not be verified.\n".utf8))
    exit(1)
}

private func identity(_ pid: pid_t, executable: String) -> (path: String, parent: pid_t) {
    var info = proc_bsdinfo()
    let size = Int32(MemoryLayout.size(ofValue: info))
    var path = [CChar](repeating: 0, count: 4 * Int(PATH_MAX))
    guard pid > 1, proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_uid == getuid(),
          proc_pidpath(pid, &path, UInt32(path.count)) > 0, let parent = pid_t(exactly: info.pbi_ppid)
    else { fail() }
    let name = String(decoding: path.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    guard name.hasSuffix("/\(executable)") else { fail() }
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

private struct Window: Encodable {
    let native: Summary
    let predecessor: Summary?
    let combined: Summary
    var components: [String: Summary]?
}

private func verify(_ pids: [pid_t]) {
    let ids = pids.prefix(2).map { identity($0, executable: "halcyon-bar") }
    guard ids[0].path == ids[1].path, ids[0].parent == pids[1] || ids[1].parent == pids[0] else { fail() }
    if [4, 5, 6, 7, 10].contains(pids.count) {
        let wm = identity(pids[2], executable: "halcyon-wm")
        let worker = identity(pids[3], executable: "halcyon-wm")
        guard wm.parent == 1, worker.parent == pids[2], worker.path == wm.path else { fail() }
        if legacyAwake {
            let assertion = identity(pids[6], executable: "caffeinate")
            guard assertion.parent == 1, assertion.path == "/usr/bin/caffeinate" else { fail() }
        } else if pids.count == 7 {
            _ = identity(pids[5], executable: "Karabiner-Console-User-Server")
            _ = identity(pids[6], executable: "Karabiner-Core-Service")
        }
        if let pointer {
            let input = identity(pids[4], executable: pointer)
            if pids.count == 6 || legacyAwake {
                let child = identity(pids[5], executable: pointer)
                guard input.parent == 1, input.path == child.path, child.parent == pids[4] else { fail() }
            }
        }
        if pids.count == 10 {
            guard identity(pids[4], executable: "aerospace").parent == pids[2],
                  identity(pids[5], executable: "aerospace").parent == pids[3],
                  identity(pids[6], executable: "AeroSpace").parent == 1,
                  identity(pids[7], executable: "bash").parent == 1,
                  identity(pids[8], executable: "bash").parent == pids[7],
                  identity(pids[9], executable: "aerospace").parent == pids[8] else { fail() }
        }
    } else if pids.count == 3 {
        guard identity(pids[2], executable: "sketchybar").parent == 1 else { fail() }
    }
}

private func measure(_ pids: [pid_t], since birth: [UInt64], steps: Int) -> Window {
    verify(pids)
    var scale = mach_timebase_info_data_t()
    guard mach_timebase_info(&scale) == KERN_SUCCESS, scale.denom != 0 else { fail() }
    let start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
    var rows: [[rusage_info_v6]] = []
    for index in 0...steps {
        if index > 0 { usleep(250_000) }
        let row = pids.map(usage)
        guard row.map(\.ri_proc_start_abstime) == birth else { fail() }
        rows.append(row)
    }
    let seconds = Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start) / 1e9
    verify(pids)
    func group(_ members: Range<Int>) -> Summary {
        func sum(_ row: [rusage_info_v6], _ value: (rusage_info_v6) -> UInt64) -> UInt64 {
            members.reduce(0) { $0 + value(row[$1]) }
        }
        var footprint = [UInt64](), rss = [UInt64]()
        var above = 0, longest = 0, run = 0
        for row in rows {
            let bytes = sum(row) { $0.ri_phys_footprint }
            footprint.append(bytes)
            rss.append(sum(row) { $0.ri_resident_size })
            if bytes > 64 * 1024 * 1024 {
                run += 1
                above += 1
                longest = max(run, longest)
            } else { run = 0 }
        }
        func rate(_ value: (rusage_info_v6) -> UInt64) -> Double {
            let first = sum(rows[0], value)
            let last = sum(rows[steps], value)
            guard last >= first else { fail() }
            return Double(last - first) / seconds
        }
        let percent = Double(scale.numer) / Double(scale.denom) / 1e7
        return Summary(samples: footprint.count, elapsedSeconds: seconds, combinedFootprintBytes: Peak(footprint),
                       combinedResidentBytes: Peak(rss), samplesAbove64MiB: above, longestConsecutiveAbove64MiB: longest,
                       cpuPercentOfOneCore: rate { $0.ri_user_time + $0.ri_system_time } * percent,
                       reapedChildCPUPercentOfOneCore: rate { $0.ri_child_user_time + $0.ri_child_system_time } * percent,
                       interruptWakeupsPerSecond: rate { $0.ri_interrupt_wkups },
                       packageIdleWakeupsPerSecond: rate { $0.ri_pkg_idle_wkups })
    }
    if pids.count >= 4 {
        var components = ["bar": group(0..<2), "wm": group(2..<4)]
        if pids.count == 6 || legacyAwake {
            components["input"] = group(4..<6)
            components["mappingGuard"] = group(5..<6) // subset, never sum with input
        } else if pointer != nil { components["pointer"] = group(4..<5) }
        if legacyAwake { components["displayGuard"] = group(6..<7) }
        else if pids.count == 7 { components["keyboardUser"] = group(5..<7) }
        if pids.count == 10 {
            components["modeStreams"] = group(4..<6)
            components["standby"] = group(6..<7)
            components["watcher"] = group(7..<10)
        }
        let boundary = pids.count == 7 ? (legacyAwake ? 6 : 5) : (pids.count == 10 || pointer == "LinearMouse" ? 4 : pids.count)
        return Window(native: group(0..<boundary), predecessor: boundary < pids.count ? group(boundary..<pids.count) : nil,
                      combined: group(0..<pids.count), components: components)
    }
    let native = group(0..<2)
    return Window(native: native, predecessor: pids.count == 3 ? group(2..<3) : nil,
                  combined: pids.count == 3 ? group(0..<3) : native)
}

let args = Array(CommandLine.arguments.dropFirst())
let cohort = args.first == "--cohort"
let legacyAwake = args.first == "--legacy-awake"
let pointer = ["--legacy-awake": "halcyon-input", "--native-awake": "halcyon-input",
               "--karabiner": "halcyon-input", "--keyboard": "halcyon-input",
               "--input": "halcyon-input", "--linearmouse": "LinearMouse"][args.first ?? ""]
let desktop = args.first == "--desktop" || pointer != nil
let counts = ["--legacy-awake": [8], "--native-awake": [7], "--karabiner": [8], "--keyboard": [7], "--input": [6, 7], "--linearmouse": [6]]
guard (desktop && (counts[args.first ?? ""] ?? [5, 11]).contains(args.count)) || (cohort && [3, 4].contains(args.count)) ||
    (args.first == "--live" && args.count == 3) else { exit(64) }
let pids = args.dropFirst().compactMap { pid_t($0) }
guard Set(pids).count == args.count - 1 else { exit(64) }
verify(pids)
let birth = pids.map(usage).map(\.ri_proc_start_abstime)
let encoder = JSONEncoder()
encoder.outputFormatting = [.sortedKeys]
if cohort || desktop {
    for _ in 0..<(desktop ? 2 : 10) {
        let sample = measure(pids, since: birth, steps: 240)
        let json = try encoder.encode(sample)
        try FileHandle.standardOutput.write(contentsOf: json + Data([10]))
    }
} else {
    encoder.outputFormatting.insert(.prettyPrinted)
    print(String(decoding: try encoder.encode(measure(pids, since: birth, steps: 720).native), as: UTF8.self))
}
