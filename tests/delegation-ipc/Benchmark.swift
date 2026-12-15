import Foundation
import LocalSystem
import OfflineMetrics

private struct Usage: Codable {
    let elapsedNs: UInt64
    let owner, broker, clients, total: Cohort

    init(_ before: [TaskSample], _ after: [TaskSample]) throws {
        try expect(before.count >= 3 && before.count == after.count, "missing participant samples")
        elapsedNs = after[0].uptimeNs - before[0].uptimeNs
        owner = try Cohort([before[0]], [after[0]])
        broker = try Cohort([before[1]], [after[1]])
        clients = try Cohort(Array(before.dropFirst(2)), Array(after.dropFirst(2)))
        total = try Cohort(before, after)
    }
}

private struct Measurement: Encodable {
    let cachedEncoding: Bool
    let clients, stalled, readers, warmups, iterations: Int
    let clientNs: [String: Distribution]
    let brokerNs: [String: Distribution]
    let readerNs: [Distribution]
    let idle, busy: Usage
    let projectionsUnderLoad, peerHighWater, peerBytesHighWater, cacheHits, skippedSamples: Int
    let offered, admitted, rejected, cancelled, verified, unknown, unresolved, lateSends: Int
}

private func profile(clients: Int, warmups: Int, iterations: Int, cache: Bool) throws -> Measurement {
    let owner = try Owner()
    if !cache { try owner.command(.disableCache) }
    let agent = try owner.child()
    try owner.enroll(agent, .primary)
    var readers: [Agent] = []
    var stalled: (Agent, Permit)?
    if clients > 1 {
        let slow = try owner.child()
        stalled = try (slow, owner.enroll(slow, .reader(12)))
        for index in 1...(clients - 2) {
            let reader = try owner.child()
            try owner.enroll(reader, .reader(index))
            readers.append(reader)
        }
    }

    var samples = Measurements()
    func cycle() throws {
        func send(_ request: AgentRequest, path: String) throws -> Answer {
            guard case .answer(let result, let elapsed) = try agent.run(.request(request)) else {
                throw Problem("missing authenticated response")
            }
            samples.add(path, elapsed)
            return result
        }
        guard case .receipt(_, "verified") = try send(.arrange, path: "verifiedLayout"),
            case .rows(let data, _) = try send(.projection, path: "scopedProjection"), data.count == 3,
            case .receipt(let first, "queued") = try send(.queueResize, path: "authenticatedAdmission")
        else { throw Problem("failed first offer") }
        let input = sampleTime()
        try owner.command(.input)
        samples.add("ownerInput", sampleTime() - input)
        guard try send(.cancel(first), path: "cancel") == .receipt(first, status: "cancelled"),
            case .receipt(_, "queued") = try send(.queueResize, path: "authenticatedAdmission")
        else { throw Problem("failed cancellation or second offer") }
        let trigger = sampleTime()
        try owner.command(.revoke)
        samples.add("ownerRevoke", sampleTime() - trigger)
        let reconnect = sampleTime()
        try agent.connect(owner.launch)
        try owner.enroll(agent, .primary)
        samples.add("newConnectionAndEnrollment", sampleTime() - reconnect)
    }

    for _ in 0..<warmups { try cycle() }
    samples = Measurements()
    let idleStart = try owner.samples()
    Thread.sleep(forTimeInterval: 2)
    let start = try owner.samples()
    let idle = try Usage(idleStart, start)
    guard case .report(let baseline) = try owner.send(.report) else { throw Problem("missing baseline") }
    try owner.command(.resetMetrics)
    if let (blocked, _) = stalled {
        _ = try blocked.run(.stall)
        _ = try owner.until { $0.blockedWriters == 1 }
    }
    for (offset, reader) in readers.enumerated() { _ = try reader.run(.runTraffic(reader: offset + 1)) }
    for _ in 0..<iterations { try cycle() }
    var readerTimes: [Distribution] = []
    for reader in readers {
        guard case .traffic(let series) = try reader.run(.stopTraffic), series.count > 0 else {
            throw Problem("starved reader")
        }
        readerTimes.append(series)
    }
    let audit = try owner.audit()
    try expect(
        audit.delivered == iterations + warmups && audit.primaryInputs == audit.delivered && audit.complete
            && audit.quarantine == 0 && audit.reservations == 0 && audit.lateSends == 0, "owner regression")
    if let (blocked, permit) = stalled {
        try expect(audit.blockedWriters == 1, "no sustained backpressure")
        try owner.command(.disconnect(permit.binding.connection))
        guard case .closed = try blocked.run(.drain) else { throw Problem("post-fence delivery") }
    }
    let busy = try Usage(start, owner.samples())
    guard case .report(let report) = try owner.send(.report) else { throw Problem("missing measurements") }
    try owner.finish()
    let offered = report.offered - baseline.offered
    let admitted = report.admitted - baseline.admitted
    let verified = report.verified - baseline.verified
    let cancelled = report.cancelled - baseline.cancelled
    try expect(
        offered == 3 * iterations && admitted == offered && verified == iterations
            && cancelled == 2 * iterations && report.unknown == 0 && report.unresolved == 0
            && report.duplicate == 0 && report.denied == 0 && report.highWaterPeers == clients
            && report.skippedSamples == 0 && samples.skippedSamples == 0,
        "lost accounting")
    try expect((cache && clients > 1) == (report.cacheHits > 0), "unexpected snapshot cache use")
    let clocks = (0..<iterations).map { _ in
        let now = sampleTime()
        return sampleTime() - now
    }
    var clientTimes = samples.times.mapValues(Distribution.init)
    clientTimes["clockPair"] = Distribution(clocks)
    return Measurement(
        cachedEncoding: cache, clients: clients, stalled: stalled == nil ? 0 : 1, readers: readers.count,
        warmups: warmups, iterations: iterations,
        clientNs: clientTimes, brokerNs: report.times, readerNs: readerTimes, idle: idle, busy: busy,
        projectionsUnderLoad: readerTimes.reduce(0) { $0 + $1.count }, peerHighWater: report.highWaterPeers,
        peerBytesHighWater: report.highWaterBytes, cacheHits: report.cacheHits,
        skippedSamples: report.skippedSamples,
        offered: offered, admitted: admitted, rejected: report.denied,
        cancelled: cancelled, verified: verified, unknown: report.unknown,
        unresolved: report.unresolved, lateSends: audit.lateSends)
}

func benchmark(cache: Bool = true) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    for clients in (cache ? [1, 6] : [6]) {
        let result = try profile(clients: clients, warmups: 32, iterations: 1_024, cache: cache)
        print(String(decoding: try encoder.encode(result), as: UTF8.self))
    }
}
