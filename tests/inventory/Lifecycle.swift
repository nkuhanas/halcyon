import DesktopCore
import NativeObservation
import WindowInventory

func fixtureReadings(_ request: RailRequest) -> [MetricReading] {
    RailModule.allCases.compactMap { module in
        guard request.modules.contains(module) else { return nil }
        if module == .gpu || module == .workspaces { return .unknown(module, "Unsupported in fixture") }
        return MetricReading(module: module, value: "50%", detail: "Synthetic sample", quality: .verified,
                             sampledAt: request.at, ttl: module.ttl)
    }
}

@MainActor
final class InjectedSource: ObservationSource {
    typealias Sweep = @MainActor @Sendable (InventoryEvidence) -> Void
    typealias Readings = @MainActor @Sendable ([MetricReading]) -> Void

    var time: Tick = 1_000_000_000
    var measuredClock = false
    var clock: Tick { measuredClock ? NativeSession.now : time }
    var signal: (@MainActor @Sendable (SourceSignal) -> Void)?
    var held: Sweep?
    var holdScan = false
    var holdMetrics = false
    var metrics: (RailRequest, Readings)?
    var installs = 0
    var detaches = 0
    var reads = 0
    var requests = 0
    var samples = 0
    var violations = 0
    var demand = Set<RailModule>()
    var template = InventoryFixture.evidence()

    func install(_ onChange: @escaping @MainActor @Sendable (SourceSignal) -> Void) {
        if signal != nil { violations += 1 }
        installs += 1
        signal = onChange
    }

    func setDemand(_ modules: Set<RailModule>) { demand = modules }

    func readInventory(at now: Tick, _ receive: @escaping Sweep) {
        if signal == nil || held != nil || demand.isEmpty { violations += 1 }
        reads += 1
        if holdScan { held = receive }
        else {
            var input = template
            input.sampledAt = now
            receive(input)
        }
    }

    func readMetrics(_ request: RailRequest, _ receive: @escaping Readings) {
        if signal == nil || metrics != nil || !request.modules.isSubset(of: demand) { violations += 1 }
        requests += 1
        samples += request.modules.count
        if holdMetrics { metrics = (request, receive) }
        else { receive(fixtureReadings(request)) }
    }

    func release() throws {
        guard let callback = held else { throw CheckError("expected one outstanding sweep") }
        held = nil
        callback(InventoryFixture.evidence(at: time))
    }

    func detach() {
        if signal == nil { violations += 1 }
        detaches += 1
        signal = nil
        held = nil
        metrics = nil
        demand = []
    }
}

@MainActor
private func firstSweepChecks() throws {
    let source = InjectedSource()
    source.holdScan = true
    var last: DesktopObservation?
    let session = NativeSession(source: source) { last = $0 }
    defer { session.stop() }
    session.start()
    try check(source.installs == 1 && source.reads == 1 && source.violations == 0, "listener missed first sweep")
    for _ in 0..<2 {
        source.signal?(.inventory)
        try source.release()
        try check(last?.inventory.coherent == false && last?.inventory.windows == [], "torn first seed")
        source.time += 120_000_000
        session.advance()
    }
    // Fresh hints arriving in the quiet part of the retry budget cannot
    // turn sustained invalidations into a permanent fast polling loop.
    for _ in 0..<12 {
        source.signal?(.inventory)
        source.time += 120_000_000
        session.advance()
    }
    try check(source.reads == 2 && source.held == nil, "missed retry backoff")
    source.time += 440_000_000
    session.advance()
    try check(source.reads == 3, "missing periodic reseed")
    try source.release()
    try check(last?.inventory.coherent == true && source.violations == 0, "failed to recover after invalidations")
}

// A completed quiet interval buys a fast first observation. Transient
// storms must still use the old spacing and may not postpone the deadline.
@MainActor
private func quietChangeChecks() throws {
    let source = InjectedSource()
    var last: DesktopObservation?
    let session = NativeSession(source: source) { last = $0 }
    defer { session.stop() }
    session.start()
    source.time += 250_000_000
    source.signal?(.inventory)
    try check(source.reads == 1 && last?.inventory.coherent == false, "first hint must withdraw synchronously")
    source.time += 1_999_999
    session.advance()
    try check(source.reads == 1, "first hint did not coalesce")
    source.signal?(.inventory)
    source.time += 1
    session.advance()
    try check(source.reads == 2 && last?.inventory.isCurrent(at: source.time) == true, "quiet change waited a full cooldown")
    for burst in 1...8 {
        let start = source.time
        for offset in 0..<120 {
            source.time = start + Tick(offset) * 1_000_000
            source.signal?(.inventory)
            session.advance()
        }
        try check(source.reads == burst + 1 && last?.inventory.issues == [.sourceGap], "rapid hints bypassed spacing")
        source.time = start + 120_000_000
        session.advance()
        try check(source.reads == burst + 2 && last?.inventory.coherent == true, "hint storm starved reseed")
    }
    try check(source.violations == 0 && last?.inventory.stamp.epoch == 9, "overlap or lost gap")
}

@MainActor
func lifecycleChecks() throws {
    try firstSweepChecks()
    try quietChangeChecks()
    let source = InjectedSource()
    var last: DesktopObservation?
    var frames = 0
    let session = NativeSession(source: source) { last = $0; frames += 1 }
    session.refresh()
    session.advance()
    try check(!session.active && frames == 0 && source.installs == 0, "implicit observation")
    session.start()
    session.start()
    guard let baseline = last?.inventory else { throw CheckError("missing seed") }
    try check(source.installs == 1 && source.reads == 1 && source.samples == 11, "duplicate owner")
    try check(baseline.coherent && source.violations == 0 && last?.metrics.count == 11, "subscription order")

    source.holdScan = true
    source.time += 2_000_000_000
    session.advance()
    let late = source.held
    let prior = frames
    for _ in 0..<10_000 { source.signal?(.inventory) }
    try check(source.reads == 2 && frames - prior <= 2 && last?.inventory.issues == [.sourceGap], "hint storm")
    try source.release()
    try check(last?.inventory.coherent == false, "accepted invalidated result")
    source.time += 120_000_000
    session.advance()
    try check(source.reads == 3, "coalesced refresh missing")
    late?(InventoryFixture.evidence(at: source.time))
    try check(last?.inventory.coherent == false, "retired callback overtook newer work")
    try source.release()
    try check(last?.inventory.coherent == true && last?.inventory.stamp.epoch == baseline.stamp.epoch + 1,
              "did not fence and reseed")
    source.signal?(.inventory)
    try check(last?.inventory.quality == .stale && last?.inventory.windows.allSatisfy { !$0.eligible } == true,
              "withheld invalidation")
    source.time += 120_000_000
    session.advance()
    let invalid = source.held
    source.signal?(.inventory)
    try source.release()
    source.time += 120_000_000
    session.advance()
    invalid?(InventoryFixture.evidence(at: source.time))
    try check(last?.inventory.coherent == false, "earlier same-stamp callback reused")
    try source.release()

    session.refresh()
    let count = source.reads
    for _ in 0..<500 { session.refresh() }
    try check(source.reads == count, "overlapping inventory calls")
    source.time += 1_200_000_000
    session.advance()
    try check(last?.inventory.issues.contains(.timedOut) == true, "no watchdog outcome")
    source.time += 8_000_000_000
    session.advance()
    try check(source.reads == count && source.requests > 1, "provider stall escaped its boundary")
    try source.release()
    try check(last?.inventory.coherent == false, "late read published after timeout")
    source.time += 120_000_000
    session.advance()
    try check(source.reads == count + 1, "lost refresh demand")
    try source.release()
    try check(last?.inventory.coherent == true && last?.inventory.windows.first?.id != baseline.windows.first?.id,
              "recovery retained old identities")

    // One lane may be stalled without blocking fresh reads on the other.
    // Issuing more work on the stalled lane would break its memory bound.
    source.holdScan = false
    source.holdMetrics = true
    session.refresh()
    guard let pending = source.metrics else { throw CheckError("missing held sensor") }
    let requested = source.requests
    let scans = source.reads
    source.time += 1_200_000_000
    session.advance()
    try check(last?.metrics.allSatisfy { $0.quality == .stale || $0.quality == .unavailable } == true,
              "timed out readings renewed")
    source.time += 8_000_000_000
    session.advance()
    session.refresh()
    try check(source.reads > scans && source.requests == requested && source.violations == 0,
              "metric stall blocked inventory or admitted another sample")
    let expiredFrames = frames
    source.metrics = nil
    pending.1(fixtureReadings(pending.0))
    try check(frames == expiredFrames, "late sensor result published after deadline")
    source.holdMetrics = false
    session.advance()
    try check(source.requests == requested + 1 && last?.metrics.first?.quality == .verified, "sensor did not recover")
    source.holdScan = true
    let oldSignal = source.signal
    guard let equal = last?.inventory else { throw CheckError("missing current seed") }
    source.signal?(.lifetime(100))
    source.time += 120_000_000
    session.advance()
    try source.release()
    let latest = last?.inventory
    try check(latest?.windows[0].id != equal.windows[0].id && latest?.windows[1].id == equal.windows[1].id,
              "lifetime signal ignored or changed unrelated windows")
    source.holdMetrics = true
    session.refresh()
    let abandoned = source.held
    let abandonedReadings = source.metrics
    session.setDemand([])
    let detached = frames
    source.time += 6_000_000_000
    session.advance()
    try check(!session.active && frames == detached && source.detaches == 1, "unrequested work")
    source.holdScan = false
    source.holdMetrics = false
    session.setDemand([.cpu])
    let newFrames = frames
    try check(session.active && last?.metrics.map(\.module) == [.cpu], "resubscribe demand")
    abandoned?(InventoryFixture.evidence(at: source.time))
    if let (request, read) = abandonedReadings { read(fixtureReadings(request)) }
    oldSignal?(.sessionLost)
    try check(session.active && frames == newFrames && last?.inventory.session != baseline.session,
              "cross-incarnation delivery")
    source.signal?(.displays)
    try check(last?.inventory.issues == [.sourceGap] && last?.inventory.displays == [], "stale topology")
    source.signal?(.sleep)
    try check(!session.active && last?.inventory.issues == [.sleeping], "sleep did not suspend")
    session.setDemand(Set(RailModule.allCases))
    try check(!session.active, "implicit restart")
    session.start()
    source.signal?(.sessionLost)
    try check(!session.active && last?.inventory.issues == [.inactive], "lingering after session change")
    session.stop()
    try check(source.installs == source.detaches && source.violations == 0, "teardown imbalance")

    // Neither a scan nor a metrics callback arrives. Withdraw old evidence
    // exactly at its individual TTL without scheduling overlapping work.
    session.start()
    source.holdScan = true
    source.holdMetrics = true
    session.refresh()
    source.time += RailModule.cpu.ttl - 1
    session.advance()
    try check(last?.metrics.first?.quality == .stale, "missing cached sensor before expiry")
    let priorExpiry = frames
    source.time += 1
    session.advance()
    try check(frames == priorExpiry + 1 && last?.metrics.first?.quality == .unavailable,
              "expired sensor stayed visible while both workers were stalled")
    try check(last?.metrics.first { $0.module == .battery }?.quality == .stale, "unrelated sensor expired")
    session.stop()
    try check(source.installs == source.detaches && source.violations == 0, "timeout teardown imbalance")
}

func providerChecks() throws {
    try check(BatterySupply("AC Power") == .adapter && BatterySupply("Battery Power") == .internalBattery
              && BatterySupply("UPS Power") == .unknown && BatterySupply(nil) == .unknown, "power attribution")
    var shared = SharedRail()
    let all = Set(RailModule.allCases)
    try check(shared.begin(at: 0) == nil && shared.nextDue == nil, "unsolicited sampling")
    for member in UInt32(1)...128 {
        try check(shared.subscribe(all, consumer: member), "valid observer denied")
    }
    try check(!shared.subscribe(all, consumer: 129), "subscriber bound")
    guard let first = shared.begin(at: 0) else { throw CheckError("no first sample") }
    try check(first.modules == all && shared.begin(at: 0) == nil, "duplicate collection")
    try check(shared.finish(first, readings: fixtureReadings(first), at: 1), "lost completion")
    try check(!shared.finish(first, readings: fixtureReadings(first), at: 1), "duplicate callback")
    for member in UInt32(1)...128 {
        let values = shared.readings(for: member, at: 1)
        try check(values.count == 11 && values.first { $0.module == .gpu }?.quality == .unavailable,
                  "missing provider or silently simulated availability")
    }
    try check(shared.counts.values.reduce(0, +) == 11, "duplicated providers")
    try check(shared.nextExpiration(after: 1) == RailModule.cpu.ttl &&
              shared.nextExpiration(after: RailModule.cpu.ttl) == RailModule.disk.ttl,
              "incorrect sensor expiration scheduling")
    shared.invalidate([.disk])
    guard let disk = shared.begin(at: 2) else { throw CheckError("lost event") }
    try check(disk.modules == [.disk], "unrelated collection")
    shared.finish(disk, readings: [], at: 3)
    let cached = shared.readings(for: 1, at: 4).first { $0.module == .disk }
    try check(cached?.quality == .stale && cached?.sampledAt == 0, "failure renewed stale evidence")
    let expired = shared.readings(for: 1, at: RailModule.disk.ttl).first { $0.module == .disk }
    try check(expired?.quality == .unavailable && expired?.value == "?", "expired sample still visible")
    guard let due = shared.begin(at: 2_000_000_001) else { throw CheckError("missing interval") }
    try check(due.modules == [.cpu, .memory], "incorrect cadence")
    for member in UInt32(1)...128 { shared.subscribe([], consumer: member) }
    shared.subscribe([.cpu], consumer: 1)
    shared.finish(due, readings: fixtureReadings(due), at: due.at + 1)
    try check(shared.readings(for: 1, at: due.at + 1).first?.quality == .unavailable, "stale resubscribe callback")
    guard let last = shared.begin(at: due.at + 2) else { throw CheckError("missing new demand") }
    try check(last.modules == [.cpu], "sensor not released")
    let samples = fixtureReadings(last)
    shared.finish(last, readings: samples + samples, at: last.at + 1)
    try check(shared.readings(for: 1, at: last.at + 1).first?.quality == .unavailable, "duplicate metric")
    shared.subscribe([], consumer: 1)
    try check(shared.nextDue == nil && shared.begin(at: .max) == nil, "idle collector")
}
