import Darwin
import DesktopCore
import Foundation
import OfflineMetrics
import PlatformSimulator

private func now() -> UInt64 { clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) }

private struct Distribution: Encodable {
    let p50, p95, p99, max: UInt64

    init(_ samples: [UInt64]) {
        let sorted = samples.sorted()
        func rank(_ percent: Int) -> UInt64 { sorted[(samples.count * percent + 99) / 100 - 1] }
        p50 = rank(50)
        p95 = rank(95)
        p99 = rank(99)
        max = rank(100)
    }
}

private struct Timing: Encodable {
    let windows: Int
    let workload: String
    let warmups, verified, editsPerCommit: Int
    let timerNs, prepareNs, issueAndVerifyNs, commitPathNs, fullReadbackNs: Distribution
    let batchCpuNs: UInt64
    let before, after: TaskSample
}

// A synthetic pair of tiles per row permits a local resize or whole-workspace
// display removal and reattachment. One window generation per lifetime.
private func layout(_ count: Int, display: SimDisplay?, resized: Bool = false) -> SimScene {
    let target = display ?? primary
    let origin = display == nil ? 0 : -1200
    let home = SpaceID("owner.14")
    var rows: [SimWindow] = []
    rows.reserveCapacity(count)
    for i in 0..<count {
        let number = UInt64(i + 1)
        let ref = WindowID(session: login, epoch: 1, generation: number)
        let id = SimIdentity(window: number, id: ref, pid: 19, birth: 4)
        let leftWidth = resized && i < 2 ? 700 : 600
        let frame = SimFrame(
            x: origin + (i % 2 == 0 ? 0 : leftWidth), y: 34 + (i / 2) * 40,
            width: i % 2 == 0 ? leftWidth : 1200 - leftWidth, height: 40)
        rows.append(
            SimWindow(
                id: id, space: home, display: target, frame: frame,
                visibility: display == nil ? .hidden : .visible))
    }
    return SimScene(displays: display.map { [primary, $0] } ?? [primary], windows: rows)
}

private func measure(_ count: Int, reflow: Bool, timer: Distribution) throws -> Timing {
    let warmups = 50
    let trials = 1_000
    let expectedChanges = reflow ? count : 2
    let seed = layout(count, display: external)
    let changed = layout(count, display: reflow ? nil : external, resized: !reflow)
    var sim = try SimExecutor(seed: seed)
    var prepare: [UInt64] = []
    var issue: [UInt64] = []
    var total: [UInt64] = []
    var read: [UInt64] = []
    prepare.reserveCapacity(trials)
    issue.reserveCapacity(trials)
    total.reserveCapacity(trials)
    read.reserveCapacity(trials)
    var initial: TaskSample?
    for step in 1...(warmups + trials) {
        if step == warmups + 1 { initial = TaskSample.read() }
        let next: SimScene
        if step % 2 == 1 {
            next = changed
        } else {
            next = reflow ? layout(count, display: panel(2, UInt64(2 + step / 2))) : seed
        }
        let start = now()
        let command = try sim.prepare(operation: UInt64(step), desired: next)
        let prepared = now()
        let receipt = sim.issue(command)
        let committed = now()
        let observed = sim.readback
        let end = now()
        try require(
            receipt.outcome == .verified && observed == next && sim.snapshot.confirmed == next
                && command.edits.count == expectedChanges, "failed measurement step \(step)")
        if step > warmups {
            prepare.append(prepared - start)
            issue.append(committed - prepared)
            total.append(committed - start)
            read.append(end - committed)
        }
    }
    guard let before = initial else { throw Mismatch(description: "missing warm counter") }
    let after = withExtendedLifetime(sim) { TaskSample.read() }
    return Timing(
        windows: count, workload: reflow ? "fold-reconnect" : "resize", warmups: warmups, verified: total.count,
        editsPerCommit: expectedChanges, timerNs: timer, prepareNs: Distribution(prepare),
        issueAndVerifyNs: Distribution(issue), commitPathNs: Distribution(total),
        fullReadbackNs: Distribution(read), batchCpuNs: after.cpuNs - before.cpuNs, before: before, after: after)
}

func benchmark() throws {
    #if DEBUG
        throw Mismatch(description: "benchmark requires a release build")
    #else
        let timer = Distribution(
            (0..<1_000).map { _ in
                let start = now()
                return now() - start
            })
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        for count in [30, 150, 1_000] {
            for reflow in [false, true] {
                let result = try measure(count, reflow: reflow, timer: timer)
                print(String(decoding: try encoder.encode(result), as: UTF8.self))
            }
        }
    #endif
}
