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
}

private func checkTilingTimings() throws {
    var log = TilingTimings()
    check(log.report == nil)
    log.requested(received: 10, sent: 15)
    log.started(at: 52)
    log.split(firstSeen: 44, submitted: 63, plan: 3, verified: 93)
    // Dropped callback and duplicate reports cannot create favorable samples.
    log.requested(received: 120, sent: 125)
    log.split(firstSeen: 140, submitted: 155, plan: 1, verified: 170)
    log.removed(missing: 200, verified: 223)
    let data = log.report!
    check(data.splits == 1 && data.omitted == 1 && data.removals == 1)
    check(data.receiptToLaunchNS?.median == 5 && data.launchToCallbackNS?.max == 37)
    check(data.launchToCandidateNS?.median == 29 && data.candidateToSubmitNS?.median == 19)
    check(data.receiptToVerifiedNS?.median == 83 && data.candidateToVerifiedNS?.median == 49)
    check(data.submitToVerifiedNS?.median == 30 && data.missingToReflowNS?.median == 23)
    for i in 1...2100 {
        let t = UInt64(i)
        log.requested(received: t, sent: t+1)
        log.started(at: t+2)
        log.split(firstSeen: t+3, submitted: t+4, plan: 1, verified: t+5)
        log.removed(missing: t, verified: t+1)
    }
    check(log.report?.splits == 2048 && log.report?.removals == 2048 && log.report?.omitted == 107)
    let terminal = Progress.finished(WriterReceipt(writes: 67, frames: 81, visibleSplits: 17, tiling: log.report))
    let wire = try Wire.encode(terminal)
    let decoded = try JSONDecoder().decode(Progress.self, from: wire)
    check(wire.count < 2048 && decoded == terminal)
}
