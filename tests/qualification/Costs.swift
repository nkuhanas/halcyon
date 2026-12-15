import Darwin
import DesktopCore
import Dispatch
import Foundation
import LocalSystem
import Observer
import Synchronization

private struct Timing: Codable {
    let count: Int
    let p50, p95, p99, max: Tick
    init(_ values: [Tick]) {
        let v = values.sorted()
        count = v.count
        func percentile(_ p: Int) -> Tick { v[(v.count * p + 99) / 100 - 1] }
        p50 = percentile(50)
        p95 = percentile(95)
        p99 = percentile(99)
        max = v.last!
    }
}

private func summarize(_ values: some Encodable) throws {
    print(String(decoding: try Wire.encode(values), as: UTF8.self))
}

// Individual lookup timings include the two clock reads. Batch averages expose the
// sub-microsecond floor without subtracting an uncertain estimate from the samples.
func measureCore() throws {
    struct Record: Encodable {
        let level: Int
        let lookupNs, batchOf64Ns, reductionNs, clockNs: Timing
        let checksum: Int
        let heapDelta: Int64?
    }
    for (level, tier) in Tier.levels.enumerated() {
        var d = fresh(try Profile.load())
        try apply(tier.sample(1), 1, &d)
        let ids = d.project(ViewScope()).workspaces.map(\.space.id)
        let scope = ViewScope(spaces: Set(ids))
        let count = 4096
        var singles = [Tick](repeating: 0, count: count)
        var batches = singles
        var clock = singles
        var commits = singles
        var checksum = 0
        let a = tier.sample(1)
        let b = tier.sample(1, changed: true)
        // Logical time is fixed inside every synthetic transaction.
        for i in 0..<200 {
            try apply(i % 2 == 1 ? a : b, 1, &d)
            checksum += d.workspace(ids[i % ids.count], scope: scope)?.occupied ?? -1
        }
        _ = ProcessUsage.sample()
        let live0 = ProcessUsage.sample()!.liveHeapBytes
        for i in 0..<count {
            let id = ids[(i * 137) % ids.count]
            let t0 = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
            clock[i] = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - t0
            let t1 = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
            let value = d.workspace(id, scope: scope)
            singles[i] = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - t1
            guard let n = value?.occupied else { throw Reason.missingSlot }
            checksum += n
            let t2 = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
            for j in i..<(i + 64) {
                checksum += d.workspace(ids[(j * 137) % ids.count], scope: scope)?.occupied ?? -1
            }
            batches[i] = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - t2
            let sample = i % 2 == 1 ? a : b
            let t3 = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
            guard let stamp = d.begin(at: 1), d.finish(stamp, with: sample, at: 1) == nil else {
                throw Reason.outOfOrder
            }
            commits[i] = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - t3
        }
        let live1 = ProcessUsage.sample()!.liveHeapBytes
        try check(d.journal.count == 128 && checksum > 0, "measurement observed all resources")
        try summarize(
            Record(
                level: level, lookupNs: Timing(singles), batchOf64Ns: Timing(batches),
                reductionNs: Timing(commits), clockNs: Timing(clock), checksum: checksum,
                heapDelta: live1.flatMap { end in live0.map { Int64(end) - Int64($0) } }))
    }
}

// Native concurrent intent changes, with the real out-of-band gate and a full
// scheduler. A synthetic foreground operation remains outside all product targets.
func measurePressure() throws {
    struct Record: Encodable {
        let totals: Accounting
        let preemptToLastInvalidationNs, admissionNs, readyToIssueNs: Timing
        let acceptedPerActivePrincipalMin, acceptedPerActivePrincipalMax, obsoleteIssued,
            longestWaitVisits: Int
    }
    let control = try SessionControl()
    let go = DispatchSemaphore(value: 0)
    let done = DispatchSemaphore(value: 0)
    let origin = Atomic<UInt64>(0)
    let rounds = 1200
    DispatchQueue(label: "qualification.intent", qos: .userInitiated).async {
        for _ in 0..<rounds {
            go.wait()
            origin.store(monotonic(), ordering: .releasing)
            control.supersede()
            done.signal()
        }
    }
    var q = Admission()
    var admission: [Tick] = []
    var preemption: [Tick] = []
    var delay: [Tick] = []
    var got: [PrincipalID: Int] = [:]
    var issuedObsolete = 0
    var longest = 0
    let owners = (0..<100).map { PrincipalID("synthetic.\($0)") }
    for round in 0..<rounds {
        let population = [6, 24, 100][(round / 10) % 3]
        var running: [Admission.Ticket] = []
        var last: [PrincipalID: Int] = [:]
        let epoch = control.currentIntent
        // Rotate arrivals, change the population and mix 1…4 credit jobs.
        for i in 0..<128 {
            let principal = owners[(i + round * 7) % population]
            let start = monotonic()
            let t = q.offer(
                principal, cost: 1 + ((i + round) % 4), intent: i % 3 == 0 ? epoch : nil, at: start)
            if let t {
                admission.append(monotonic() - start)
                got[t.principal, default: 0] += 1
            }
        }
        try check(q.held == Admission.width, "unsaturated round")
        go.signal()
        while let t = q.take() {
            running.append(t)
            delay.append(monotonic() - t.received)
            longest = max(longest, running.count - last[t.principal, default: 0])
            last[t.principal] = running.count
        }
        try check(done.wait(timeout: .now() + 1) == .success, "intent producer stalled")
        let instant = origin.load(ordering: .acquiring)
        // Revalidate at the issue boundary. Intent invalidates only conflicting work.
        for t in running {
            if let captured = t.intent, captured != control.currentIntent {
                q.finish(t, cancelled: true)
            } else {
                if t.intent != nil { issuedObsolete += 1 }
                q.finish(t)
            }
        }
        preemption.append(monotonic() - instant)
        let published = q.totals
        try check(published.terminal == 32 && published.unresolved == 0, "outcomes not retained")
        for (i, t) in running.enumerated() { q.release(t, delivered: (round + i) % 11 != 0) }
        try balanced(q.totals)
    }
    try check(got.count == 100 && issuedObsolete == 0 && q.held == 0, "starvation or stale issue")
    try summarize(
        Record(
            totals: q.totals, preemptToLastInvalidationNs: Timing(preemption),
            admissionNs: Timing(admission), readyToIssueNs: Timing(delay),
            acceptedPerActivePrincipalMin: got.values.min()!,
            acceptedPerActivePrincipalMax: got.values.max()!, obsoleteIssued: issuedObsolete,
            longestWaitVisits: longest))
}
