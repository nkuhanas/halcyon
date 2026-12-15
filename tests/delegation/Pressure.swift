import Darwin
import Delegation
import DesktopCore
import Foundation
import OfflineMetrics

private func nanos() -> UInt64 { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) }

private struct Stats: Encodable {
    let p50, p95, p99, max: UInt64

    init(_ samples: [UInt64]) {
        let ordered = samples.sorted()
        func rank(_ p: Int) -> UInt64 { ordered[(ordered.count * p + 99) / 100 - 1] }
        p50 = rank(50)
        p95 = rank(95)
        p99 = rank(99)
        max = rank(100)
    }
}

private struct Timings {
    var owner: UInt64 = 0
    var preempt: UInt64 = 0
    var cancel: UInt64 = 0
    var revoke: UInt64 = 0
    var cleanup: UInt64 = 0
    var queueAge: UInt64 = 0
    var issue: UInt64 = 0
}

// Each peer holds both reservations, one issued and one held before dispatch.
// Fill the egress queue too. The benchmark keeps all other peers saturated
// while one peer is cancelled, refilled, revoked and replaced.
private struct Peer {
    let channel: LeaseChannel
    let issued: UInt64
    var unissued: UInt64
    var queuedAt: UInt64
    let issueTime: UInt64
    let scope: LeaseScope
    let cursor: LeaseCursor
    let first, second: LeaseWindow

    init(_ broker: inout DelegationBroker, index: Int, turn: Int) throws {
        let n = UInt64(index)
        let identity = identity(&broker, n, session: "U\(index).\(turn)")
        first = window(11 + 2 * n)
        second = window(12 + 2 * n)
        scope = LeaseScope(
            allocation: n + 8, display: DisplayID(session: login, epoch: 1, generation: n + 2),
            workspace: SpaceID("Q\(index)"), workspaceGeneration: 5, windows: [first, second])
        channel = try require(broker.enroll(identity: identity, scope: scope, expires: .max))
        let models = [first: UInt64(1), second: 1]
        try expect(broker.publish(channel, current: scope, models: models))
        cursor = try require(broker.subscribe(channel)).cursor
        try expect(broker.updateWidget(channel, text: "Working"))
        for _ in 1...4 {
            let frame = try require(broker.beginEncoding(channel))
            try expect(broker.finishEncoding(channel, ticket: frame))
        }
        let start = nanos()
        issued = try admission(
            broker.offer(channel, key: 1, intent: .editModel(.increment), targets: [first], revision: 1))
        var handedOff: UInt64 = 0
        try expect(
            broker.dispatch(
                channel, id: issued, current: scope, revision: 1, touching: [first],
                performing: .editModel(.increment), observedAt: initialCut
            ) {
                handedOff = nanos()
            })
        issueTime = handedOff - start
        unissued = try admission(
            broker.offer(channel, key: 2, intent: move([second]), targets: [second], revision: 1))
        queuedAt = nanos()
    }
}

private struct Pressure {
    var broker = DelegationBroker(login: login)
    var peers: [Peer] = []
    var primary = Owner()
    var tick: Tick = 0
    var staleIssues = 0

    init(count: Int) throws {
        primary.delivered.reserveCapacity(1024)
        for index in 0..<count {
            peers.append(try Peer(&broker, index: index, turn: 0))
        }
        try expect(broker.activeCount == count && broker.pendingFrames == count * 4)
        if count == DelegationBroker.channelLimit {
            let another = identity(&broker, 101)
            try expect(broker.enroll(identity: another, scope: scope(101), expires: 100) == nil)
        }
    }

    mutating func turn(_ index: Int) throws -> Timings {
        tick += 1
        broker.advance(to: tick)
        let i = index % peers.count
        let next = (i + 1) % peers.count
        let current = peers[i]
        var result = Timings()
        let stale = broker.attentionTicket()

        // Owner arrival coincides with a single bounded ingress turn. Include
        // that predecessor and the expired foreground check in owner latency.
        let arrival = nanos()
        try expect(
            broker.offer(
                current.channel, key: tick + 4, intent: move([current.second]), targets: [current.second],
                revision: 1
            ) == .denied(.busy))
        try expect(broker.beginEncoding(current.channel) == nil)
        broker.ownerIntent()
        result.preempt = nanos() - arrival
        try expect(!broker.issueAttention(stale) { staleIssues += 1 })
        primary.input(tick)
        result.owner = nanos() - arrival

        // Cancel an unrelated unissued task without draining the backlog.
        let other = peers[next]
        let start = nanos()
        try expect(broker.cancel(other.channel, id: other.unissued))
        result.cancel = nanos() - start
        peers[next].unissued = try admission(
            broker.offer(
                other.channel, key: tick + 3, intent: move([other.second]), targets: [other.second], revision: 1))
        peers[next].queuedAt = nanos()

        let trigger = nanos()
        result.queueAge = trigger - current.queuedAt
        var fence: UInt64 = 0
        try expect(broker.revoke(current.channel) { fence = nanos() })
        let cleaned = nanos()
        result.revoke = fence - trigger
        result.cleanup = cleaned - fence
        try expect(
            !broker.dispatch(
                current.channel, id: current.unissued, current: current.scope, revision: 1,
                touching: [current.second], performing: move([current.second]), observedAt: initialCut
            ) { staleIssues += 1 })
        try expect(
            broker.reconcile(
                current.channel, id: current.issued, action: .editModel, target: current.first,
                evidence: .model(observedAt: freshCut, revision: 2)))
        peers[i] = try Peer(&broker, index: i, turn: index + 1)
        result.issue = peers[i].issueTime
        try expect(broker.totals.unresolved == 2 * peers.count && staleIssues == 0)
        return result
    }

    mutating func finish() throws {
        try expect(primary.delivered == Array(1...tick))
        try expect(broker.pendingFrames == 4 * peers.count && broker.quarantined == 0)
        broker.suspend()
        try expect(broker.activeCount == 0 && broker.pendingFrames == 0)
        try expect(broker.quarantined == peers.count && broker.queuedBytes == 0)
        for peer in peers {
            try expect(
                broker.reconcile(
                    peer.channel, id: peer.issued, action: .editModel, target: peer.first,
                    evidence: .model(observedAt: freshCut, revision: 2)))
        }
        try checkAccounting(broker)
        try expect(broker.totals.unknown == peers.count + Int(tick))
        try expect(broker.totals.cancelled == peers.count + 2 * Int(tick))
        try expect(broker.totals.denied == Int(tick))
    }
}

func pressureCases() throws {
    var pressure = try Pressure(count: DelegationBroker.channelLimit)
    for i in 0..<120 { _ = try pressure.turn(i) }
    try pressure.finish()
    print("PASS pressure · 100 peers, 200 reservations, 400 buffered frames, 120 owner turns, 0 stale issues")
}

private struct Report: Encodable {
    let peers, warmups, samples, pendingHighWater, bufferedHighWater: Int
    let ownerNs, preemptNs, cancelNs, revokeNs, cleanupNs, queuedToRevokeNs, offerToIssueNs,
        clockPairNs: Stats
    let before, after: TaskSample
    let offered, admitted, denied, issued, verified, unknown, cancelled, unresolved, staleIssues: Int
}

func benchmark() throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    let warmups = 100
    let count = 512
    for peers in [6, 24, 100] {
        var pressure = try Pressure(count: peers)
        var samples: [Timings] = []
        samples.reserveCapacity(count)
        for i in 0..<warmups { _ = try pressure.turn(i) }
        #if MEASURE_HEAP
            // The calibration tool supplies the process-local meter. Retain the
            // regular turn sequence and preallocated sample buffer for parity.
            bench_begin("pressure.\(peers)", count)
            for i in warmups..<(warmups + count) {
                let start = nanos()
                samples.append(try pressure.turn(i))
                bench_sample(nanos() - start)
            }
            bench_end(
                UInt64(pressure.broker.totals.admitted), UInt64(samples.count), Int32(peers * 2),
                Int32(pressure.staleIssues), Int32(pressure.broker.totals.denied))
            try pressure.finish()
        #else
            let calibration = Stats(
                (0..<count).map { _ in
                    let start = nanos()
                    return nanos() - start
                })
            let before = TaskSample.read()
            for i in warmups..<(warmups + count) { samples.append(try pressure.turn(i)) }
            let after = TaskSample.read()
            try pressure.finish()
            let totals = pressure.broker.totals
            let report = Report(
                peers: peers, warmups: warmups, samples: count, pendingHighWater: peers * 2,
                bufferedHighWater: peers * 4, ownerNs: Stats(samples.map(\.owner)),
                preemptNs: Stats(samples.map(\.preempt)), cancelNs: Stats(samples.map(\.cancel)),
                revokeNs: Stats(samples.map(\.revoke)), cleanupNs: Stats(samples.map(\.cleanup)),
                queuedToRevokeNs: Stats(samples.map(\.queueAge)), offerToIssueNs: Stats(samples.map(\.issue)),
                clockPairNs: calibration, before: before, after: after,
                offered: totals.offered, admitted: totals.admitted, denied: totals.denied, issued: totals.issued,
                verified: totals.verified, unknown: totals.unknown, cancelled: totals.cancelled,
                unresolved: totals.unresolved, staleIssues: pressure.staleIssues)
            print(String(decoding: try encoder.encode(report), as: UTF8.self))
        #endif
    }
}
// Reuse one long-lived broker. Each pass fills its peer, operation and
// subscription budgets, overruns each cursor, then disconnects or revokes.
func retention() throws {
    struct Result: Encodable {
        let warmups, cycles, peers, gaps, cancelled, unknown, remaining: Int
        let warm, settled, after: TaskSample
    }
    var broker = DelegationBroker(login: login)
    let count = DelegationBroker.channelLimit
    let warmups = 10
    let cycles = 100
    var gaps = 0
    func cycle(_ n: Int) throws {
        broker.advance(to: UInt64(n))
        var peers: [Peer] = []
        for i in 0..<count { peers.append(try Peer(&broker, index: i, turn: n)) }
        try expect(broker.pendingFrames == 4 * count && broker.reservations == 2 * count)
        for (i, p) in peers.enumerated() {
            for value in UInt64(2)...10 {
                try expect(broker.publish(p.channel, current: p.scope, models: [p.first: 1, p.second: value]))
            }
            guard case .gap = broker.replay(p.channel, after: p.cursor) else { throw Failure("missing gap") }
            gaps += 1
            try expect(broker.revoke(p.channel, reason: i.isMultiple(of: 2) ? .disconnected : .revoked))
            try expect(
                broker.reconcile(
                    p.channel, id: p.issued, action: .editModel,
                    target: p.first, evidence: .model(observedAt: freshCut, revision: 2)))
        }
        try expect(broker.pendingFrames == 0 && broker.activeCount == 0 && broker.queuedBytes == 0)
        try expect(broker.quarantined == 0 && broker.reservations == 0 && broker.totals.unresolved == 0)
        try expect(broker.receipts.count <= DelegationBroker.historyLimit)
    }
    for i in 0..<warmups { try cycle(i) }
    let warm = TaskSample.read()
    let base = broker.totals
    gaps = 0
    for i in warmups..<(warmups + cycles) { try cycle(i) }
    let settled = TaskSample.read()
    Thread.sleep(forTimeInterval: 60)
    let after = TaskSample.read()
    let totals = broker.totals
    try checkAccounting(broker)
    let result = Result(
        warmups: warmups, cycles: cycles, peers: count, gaps: gaps, cancelled: totals.cancelled - base.cancelled,
        unknown: totals.unknown - base.unknown, remaining: totals.unresolved, warm: warm, settled: settled,
        after: after)
    try expect(gaps == count * cycles && result.cancelled == gaps && result.unknown == gaps)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    print(String(decoding: try encoder.encode(result), as: UTF8.self))
}
