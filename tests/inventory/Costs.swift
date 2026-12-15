import Darwin
import DesktopCore
import Dispatch
import Foundation
import NativeObservation
import OfflineMetrics
import WindowInventory

private struct Distribution: Encodable {
    let p50, p95, p99, max: UInt64
    init(_ raw: [UInt64]) {
        let ordered = raw.sorted()
        func rank(_ n: Int) -> UInt64 { ordered[(ordered.count * n + 99) / 100 - 1] }
        p50 = rank(50)
        p95 = rank(95)
        p99 = rank(99)
        max = rank(100)
    }
}

private struct Measurement: Encodable {
    let workload: String
    let windows, applications, consumers, warmups, count, changed, samples, reads: Int
    let latencyNs, threadCPUNs: Distribution
    let before, after: TaskSample
}

private struct IdleMeasurement: Encodable {
    let workload: String
    let seconds, windows, applications, consumers, changed, samples, reads: Int
    let before, after: TaskSample
}

private func printResult<T: Encodable>(_ row: T) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    print(String(decoding: try encoder.encode(row), as: UTF8.self))
}

private func fixtures(_ windows: Int, shifted: Bool) -> InventoryEvidence {
    var apps: [ObservedApplication] = []
    for i in 0..<(windows / 5) {
        let process = ProcessIdentity(pid: Int32(i + 1), birth: UInt64(i + 1))
        apps.append(ObservedApplication(
            process: process, name: "Fixture", access: .observed, hidden: false, frontmost: i == 0))
    }
    var metadata: [ServerWindow] = []
    var access: [AccessWindow] = []
    for i in 0..<windows {
        let pid = apps[i / 5].id.pid
        let x = 10 + (i % 40) * 32 + ((shifted && i == 0) ? 1 : 0)
        let y = 40 + (i / 40) * 24
        let frame = PointRect(x, y, 28, 18)
        metadata.append(ServerWindow(number: UInt32(i + 1), pid: pid, frame: frame, onScreen: true))
        access.append(AccessWindow(token: UInt64(i + 1), pid: pid, frame: frame, minimized: false, focused: i == 0))
    }
    return InventoryEvidence(sampledAt: 1_000_000_000, displays: InventoryFixture.evidence().displays,
                             applications: apps, server: metadata, access: access)
}

private func measure(
    _ workload: String, windows: Int, consumers: Int, count: Int,
    _ step: (Int) throws -> (changed: Int, samples: Int, reads: Int)
) throws {
    let warmups = 32
    var times: [UInt64] = []
    var cpu: [UInt64] = []
    cpu.reserveCapacity(count)
    times.reserveCapacity(count)
    var changes = 0, samples = 0, reads = 0
    for i in 0..<warmups { _ = try step(i) }
    let before = TaskSample.read()
    for i in warmups..<(warmups + count) {
        let c = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        let t = DispatchTime.now().uptimeNanoseconds
        let result = try step(i)
        times.append(DispatchTime.now().uptimeNanoseconds - t)
        cpu.append(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - c)
        changes += result.changed
        samples += result.samples
        reads += result.reads
    }
    let after = TaskSample.read()
    try printResult(Measurement(
        workload: workload, windows: windows, applications: windows / 5, consumers: consumers,
        warmups: warmups, count: count, changed: changes, samples: samples, reads: reads,
        latencyNs: Distribution(times), threadCPUNs: Distribution(cpu), before: before, after: after))
}

private func moves(_ windows: Int) throws {
    let a = fixtures(windows, shifted: false)
    let b = fixtures(windows, shifted: true)
    var ledger = InventoryReducer(session: SessionID("benchmark"))
    try measure("inventory-move", windows: windows, consumers: 1, count: 256) { index in
        var input = index.isMultiple(of: 2) ? a : b
        input.sampledAt += UInt64(index) * 100_000_000
        let prior = ledger.snapshot.revision
        guard let stamp = ledger.next, ledger.commit(input, stamp: stamp, at: input.sampledAt),
            ledger.snapshot.revision == prior + 1 && ledger.snapshot.windows.count == windows,
            ledger.snapshot.windows.first?.eligible == true && ledger.snapshot.windows.first?.id.generation == 1
        else { throw CheckError("lost changed frame") }
        return (1, windows * 2, 1)
    }
}

private func sharing(_ consumers: Int, isolated: Bool) throws {
    var stores = Array(repeating: SharedRail(), count: isolated ? consumers : 1)
    for index in 0..<consumers {
        try check(stores[isolated ? index : 0].subscribe(Set(RailModule.allCases), consumer: UInt32(index)),
                  "rail subscription")
    }
    let label = isolated ? "rail-isolated" : "rail-shared"
    try measure(label, windows: 0, consumers: consumers, count: 512) { tick in
        let now = Tick(tick) * 100_000_000
        var reads = 0, samples = 0, rows = 0
        for i in stores.indices {
            if let work = stores[i].begin(at: now) {
                let result = fixtureReadings(work)
                guard stores[i].finish(work, readings: result, at: now) else { throw CheckError("sample rejected") }
                reads += 1
                samples += result.count
            }
        }
        for index in 0..<consumers {
            let view = stores[isolated ? index : 0].readings(for: UInt32(index), at: now)
            rows += view.count
        }
        guard rows == consumers * 11 else { throw CheckError("missing shared projection") }
        return (rows, samples, reads)
    }
}

func benchmark() throws {
    for count in [30, 150, 1_000] { try moves(count) }
    for consumers in [1, 2, 24, 100] { try sharing(consumers, isolated: false) }
    try sharing(24, isolated: true)
}

// Stationary inventory with a consumer. Use the actual timer and main queue
// for scheduling. Only injected payloads and this process's own counters.
@MainActor
func idle(seconds: Int) async throws {
    let source = InjectedSource()
    source.template = fixtures(30, shifted: false)
    source.measuredClock = true
    var frames = 0
    var valid = true
    let session = NativeSession(source: source, automatic: true) {
        valid = valid && $0.inventory.coherent && $0.inventory.windows.count == 30
        frames += 1
    }
    session.start()
    defer { session.stop() }
    let baselineReads = source.reads, baselineSamples = source.samples, initial = frames
    let before = TaskSample.read()
    try await Task.sleep(for: .seconds(seconds))
    let after = TaskSample.read()
    try check(valid && source.violations == 0 && frames >= 2 && source.reads > 0, "invalid stationary session")
    if seconds >= 4 { try check(source.reads > baselineReads, "scheduler did not run") }
    try printResult(IdleMeasurement(
        workload: "fixture-idle", seconds: seconds, windows: 30, applications: 6, consumers: 1,
        changed: frames - initial, samples: source.samples - baselineSamples, reads: source.reads - baselineReads,
        before: before, after: after))
}
