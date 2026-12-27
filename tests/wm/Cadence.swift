import ApplicationServices
import Darwin
import Foundation
import WindowSession

private let ms: UInt64 = 1_000_000

func checkCadence() throws {
    // Same monotonic clock as the controller with no wall-clock sleeps.
    var schedule = ObservationSchedule()
    check(schedule.ready(0))
    schedule.begin(0)
    check(!schedule.ready(649 * ms) && schedule.ready(650 * ms))
    for _ in 0..<10_000 { schedule.request(ms) }
    check(schedule.expedited == 8 * ms && !schedule.ready(7 * ms))
    schedule.begin(8 * ms)
    check(schedule.expedited == nil)
    schedule.request(28 * ms)
    schedule.request(19 * ms)
    schedule.request(45 * ms)
    check(schedule.expedited == 19 * ms)
    // A bar scan or hover can happen before the pending cut is due.
    schedule.begin(17 * ms)
    check(schedule.expedited == 25 * ms)
    schedule.begin(25 * ms)
    check(schedule.expedited == nil && !schedule.ready(674 * ms))

    var probe = WindowProbe()
    check(probe.next(after: 0) == nil)
    probe.restart(at: 50 * ms)
    var now = 50 * ms, retries = 0
    while let time = probe.next(after: now) {
        check(time > now && time <= 730 * ms)
        now = time
        retries += 1
    }
    check(retries == 13 && probe.next(after: 10_000 * ms) == nil)
    probe.restart(at: 120 * ms)
    check(probe.next(after: 350 * ms) == 404 * ms)
    probe.clear()
    check(probe.next(after: 125 * ms) == nil)

    // Counterfactual waits before AX work, not total latency. Model the
    // previous 100 ms controller ticks and 650 ms idle deadline. No unrelated
    // pointer, bar or app events. Deliver one launch invalidation at t=0.
    var old = [Int](), current = [Int]()
    for phase in 0..<100 {
        for ready in stride(from: 0, through: 600, by: 1) {
            var first = phase
            while first < ready { first += 700 }
            old.append(first + 100 - ready)
            var policy = ObservationSchedule()
            var pending = WindowProbe()
            pending.restart(at: 0)
            policy.request(0)
            var elapsed: UInt64 = 0
            while elapsed < UInt64(ready) * ms {
                check(policy.ready(elapsed))
                policy.begin(elapsed)
                guard let next = pending.next(after: elapsed) else { fatalError("Probe exhausted") }
                policy.request(next)
                elapsed = policy.expedited!
            }
            current.append(Int(elapsed / ms) - ready)
        }
    }
    func metric(_ samples: [Int]) -> String {
        let s = samples.sorted()
        return [50, 95, 100].map { String(s[(s.count * $0 - 1) / 100]) }.joined(separator: "/")
    }
    check(current.count == 60_100 && current.max()! <= 120 && zip(current, old).allSatisfy { $0 <= $1 })
    print("PASS · 60,100 synthetic launch schedules · scheduler-only p50/p95/max \(metric(old)) → \(metric(current)) ms")
    try checkTilingTimings()
    checkWindowReadiness()
}

private func checkTilingTimings() throws {
    var log = TilingTimings()
    check(log.report == nil)
    log.requested(received: 10, sent: 15)
    log.started(at: 52)
    log.split(firstSeen: 44, matched: 57, submitted: 63, plan: 3, verified: 93)
    // Dropped callback and duplicate reports cannot create favorable samples.
    log.requested(received: 120, sent: 125)
    log.split(firstSeen: 140, matched: 150, submitted: 155, plan: 1, verified: 170)
    log.removed(missing: 200, verified: 223)
    let data = log.report!
    check(data.splits == 1 && data.omitted == 1 && data.removals == 1)
    check(data.receiptToLaunchNS?.median == 5 && data.launchToCallbackNS?.max == 37)
    check(data.launchToCandidateNS?.median == 29 && data.candidateToSubmitNS?.median == 19)
    check(data.candidateToMatchNS?.median == 13 && data.matchToSubmitNS?.median == 6)
    check(data.receiptToVerifiedNS?.median == 83 && data.candidateToVerifiedNS?.median == 49)
    check(data.submitToVerifiedNS?.median == 30 && data.missingToReflowNS?.median == 23)
    for i in 1...2100 {
        let t = UInt64(i)
        log.requested(received: t, sent: t+1)
        log.started(at: t+2)
        log.split(firstSeen: t+3, matched: t+3, submitted: t+4, plan: 1, verified: t+5)
        log.removed(missing: t, verified: t+1)
    }
    check(log.report?.splits == 2048 && log.report?.removals == 2048 && log.report?.omitted == 107)
    let terminal = Progress.finished(WriterReceipt(writes: 67, frames: 81, visibleSplits: 17, tiling: log.report))
    let wire = try Wire.encode(terminal)
    let decoded = try JSONDecoder().decode(Progress.self, from: wire)
    check(wire.count < 2048 && decoded == terminal)

    // A full command history and a crowded desk must never drop the sample.
    func traces<T: Decodable>(_ count: Int, _ row: (Int) -> String) throws -> [T] {
        try JSONDecoder().decode([T].self, from: Data("[\((0..<count).map(row).joined(separator: ","))]".utf8))
    }
    let trail: [CommandTrace] = try traces(24) {
        #"{"at":\#(1_797_814_117_294 + $0),"route":"workspace.11","chosen":false,"outcome":"Workspace 11","stamped":9999,"dispatched":9999,"focusedBefore":48654,"focusedAfter":48654,"frontmost":84190}"#
    }
    let departed: [DepartureTrace] = try traces(16) {
        #"{"at":1797814117294,"window":\#(48_000 + $0),"pid":84190,"hidden":false,"onScreen":true}"#
    }
    for windows in [9, 96] {
        let desk = DeskTrace(selected: 11, shown: [1, 11], focus: 48_654, windows: (0..<windows).map {
            .init(window: UInt64(48_000 + $0), pid: 84_190, slot: 11, floating: false, visible: false) })
        let full = WriterReceipt(writes: 67, frames: 81, trail: trail, desk: desk, departed: departed)
        refuses { _ = try Wire.encode(Progress.sample(full)) }
        let packet = try Wire.encode(sample: full)
        guard case .sample(let read) = try JSONDecoder().decode(Progress.self, from: packet) else { fatalError("not a sample") }
        check(packet.count <= 4096 && read.writes == 67)
        if windows == 9 { check(read.desk == desk && read.departed == departed && read.trail?.last == trail.last) }
        else { check(read.desk == nil) }
    }
    // The private file keeps what the packet had to drop.
    var history = WindowTrace()
    history.commands = trail
    history.departed = departed
    history.receiver = [ReceiverTrace(at: 1, slot: 6, way: .accessibility)]
    history.stream = [StreamTrace(at: 1, pid: 84_190, wait: .unfocused), StreamTrace(at: 2, pid: 84_190, wait: nil)]
    history.unmanaged = [UnmanagedTrace(window: 48_001, pid: 84_190, frame: [0, 0, 2560, 1440], reason: .fullScreen)]
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = WindowTrace.url(beside: folder.appendingPathComponent("homes"))
    let writer = TraceWriter(file)
    writer.submit(WindowTrace())
    writer.submit(history)
    writer.flush()
    check(WindowTrace.read(file) == history)
    check(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
    let small = Progress.sample(WriterReceipt(writes: 1, frames: 1, trail: Array(trail.prefix(3))))
    guard case .sample(let receipt) = small else { fatalError("not a sample") }
    check(try JSONDecoder().decode(Progress.self, from: Wire.encode(sample: receipt)) == small)
}

private func checkWindowReadiness() {
    let role = kAXStandardWindowSubrole as NSString
    let no = NSNumber(value: false), yes = NSNumber(value: true)
    var missing = AXError.attributeUnsupported, slow = AXError.cannotComplete
    let absent = AXValueCreate(.axError, &missing)!
    let timeout = AXValueCreate(.axError, &slow)!
    check(WindowTraits.ordinary([role, no, no, no]))
    check(WindowTraits.ordinary([role, no, absent, NSNull()]))
    for invalid in [[role, no, no], [kAXDialogSubrole as NSString, no, no, no],
                    [role, yes, no, no], [role, no, no, yes], [role, no, yes, no],
                    [role, no, timeout, no], [role, no, no, timeout], [role, absent, no, no],
                    [role, no, "0" as NSString, no]] as [[AnyObject]] {
        check(!WindowTraits.ordinary(invalid))
    }

    // Same callback and CG row in each pair. Vary only when AX can
    // corroborate it. Repeated sightings cannot extend the retry tail.
    var previous = [Int](), revised = [Int]()
    for cut in [80, 116, 160, 216, 284, 364, 456] {
        for lag in 1...100 {
            for early in [false, true] {
                var probe = WindowProbe()
                probe.restart(at: 0)
                var now = UInt64(cut) * ms
                var tries = 0
                while now < UInt64(cut + lag) * ms {
                    if early { probe.candidate(at: now) }
                    guard let next = probe.next(after: now) else { fatalError("missing AX check") }
                    now = max(next, now + 8 * ms)
                    tries += 1
                    check(tries <= 13)
                }
                let wait = Int(now / ms) - cut - lag
                if early { revised.append(wait) } else { previous.append(wait) }
                check(probe.next(after: 680 * ms) == nil)
                probe.restart(at: 1_000 * ms)
                check(probe.next(after: 1_216 * ms) == 1_284 * ms)
            }
        }
    }
    func metric(_ values: [Int]) -> String {
        let s = values.sorted()
        return [50, 95, 100].map { String(s[(s.count * $0 - 1) / 100]) }.joined(separator: "/")
    }
    check(revised.count == 700 && revised.max()! < previous.max()!)
    print("PASS · bounded AX batch traits and 700 synthetic late handles · wait-only p50/p95/max \(metric(previous)) → \(metric(revised)) ms")
}
