import DesktopCore
import LocalSystem
import Observer
import Synchronization

private struct Now: ObservationClock {
    let time: Tick
    func now() -> Tick { time }
}

private final class Script: ObservationPort, Sendable {
    private struct State: Sendable {
        var attaches = 0, reads = 0, active = 0, stops = 0
        var events: [SourceEvent] = []
    }
    private let state = Mutex(State())
    var descriptor: Int32 { -1 }
    var attaches: Int { state.withLock { $0.attaches } }
    var reads: Int { state.withLock { $0.reads } }
    var active: Int { state.withLock { $0.active } }
    var stops: Int { state.withLock { $0.stops } }
    func subscribe() throws { state.withLock { $0.attaches += 1 } }
    func request() throws {
        try state.withLock {
            guard $0.active == 0 else { throw Failure.mismatch("two in flight") }
            $0.active += 1
            $0.reads += 1
        }
    }
    func receive() throws -> [SourceEvent] { state.withLock { $0.events } }
    func stop() {
        state.withLock {
            $0.active = 0
            $0.stops += 1
        }
    }
    func send(_ batch: [SourceEvent], to feed: Feed, at t: Tick, subscriber: Bool = true) {
        state.withLock {
            $0.events = batch
            for case .observation in batch { $0.active -= 1 }
        }
        feed.receive(clock: Now(time: t), observing: subscriber)
        state.withLock { $0.events = [] }
    }
}

func feedCases() throws {
    let script = Script()
    let feed = try Feed(policy: Profile.load(), makePort: { script })
    feed.advance(at: 0)
    script.send([.connected], to: feed, at: 1)
    feed.advance(at: 2)
    for _ in 0..<1_000 {
        feed.demand()
        feed.advance(at: 3)
    }
    try check(script.reads == 1 && script.active == 1 && feed.health.coalesced == 1_000, "shared refresh")
    script.send([.observation(example(4), ReadCost())], to: feed, at: 5)
    try check(feed.desk.quality(at: 6) == .verified && feed.completions == 1, "seed")
    let first = feed.desk.project(ViewScope()).windows.first?.id
    feed.demand()
    feed.advance(at: 2 + 250 * ms)
    feed.advance(at: 2 + 550 * ms)
    try check(feed.desk.state(.focus, at: 2 + 550 * ms).reason == .providerSlow, "slow state")
    script.send([.observation(example(600 * ms), ReadCost())], to: feed, at: 601 * ms)
    try check(feed.desk.quality(at: 602 * ms) == .verified, "delayed valid receipt")
    script.send([.invalidated], to: feed, at: 603 * ms)
    feed.advance(at: 604 * ms)
    for _ in 0..<100 {
        script.send(Array(repeating: .invalidated, count: 100), to: feed, at: 605 * ms)
        feed.advance(at: 606 * ms)
    }
    try check(
        script.reads == 3 && feed.health.queuedFollowUp && feed.health.hints == 10_001,
        "bounded hint coalescing")
    script.send([.observation(example(607 * ms), ReadCost())], to: feed, at: 608 * ms)
    try check(feed.desk.state(.membership, at: 609 * ms).reason == .invalidated, "torn observation")
    feed.advance(at: 855 * ms)
    script.send([.observation(example(856 * ms), ReadCost())], to: feed, at: 857 * ms)
    try check(
        script.reads == 4 && feed.health.followUps == 1 && !feed.health.queuedFollowUp, "follow-up count")
    script.send([.invalidated], to: feed, at: sec, subscriber: false)
    feed.advance(at: 62 * sec)
    try check(script.reads == 4 && feed.deadline == nil, "no polling")
    feed.demand()
    feed.advance(at: 63 * sec)
    feed.advance(at: 65 * sec)
    try check(feed.health.link == .disconnected && feed.health.lastFailure == .timeout, "provider stall")
    try check(feed.desk.quality(at: 65 * sec) == .stale && feed.desk.focused != nil, "last good retained")
    // Virtual time can cross the retry deadline before the native lane is scheduled.
    feed.joinRetirement()
    feed.advance(at: 66 * sec)
    script.send([.connected], to: feed, at: 66 * sec)
    try check(feed.desk.epoch == 2 && feed.desk.focused == nil, "no stale identity across epochs")
    feed.advance(at: 66 * sec)
    script.send([.observation(example(66 * sec), ReadCost())], to: feed, at: 66 * sec + 1)
    try check(feed.desk.project(ViewScope()).windows.first?.id != first, "new process aliases")
    script.send([.lost(.disconnected)], to: feed, at: 67 * sec)
    for i in 1...3 {
        feed.joinRetirement()
        let next = Tick(67 + i * 4) * sec
        feed.advance(at: next)
        script.send([.lost(.unreachable)], to: feed, at: next)
    }
    feed.joinRetirement()
    feed.advance(at: 200 * sec)
    try check(script.attaches == 5 && script.stops == 5 && feed.deadline == nil, "retry storm")
    feed.demand()
    feed.advance(at: 201 * sec)
    try check(script.attaches == 6, "bounded retry can still be requested")
    feed.stop(at: 202 * sec)
    feed.joinRetirement()
    for failure in [Reason.absent, .malformed, .disabled, .incompatible, .outputLimit, .unauthorized] {
        let missing = try Feed(policy: Profile.load(), makePort: { throw failure })
        missing.advance(at: 10)
        try check(
            missing.health.lastFailure == failure && missing.desk.quality(at: 11) == .unavailable,
            "typed startup failure")
    }
    try lateFeedCases()
    print("PASS · 10,001 hints, coalesced refresh, age, stall, timeout, epoch, bounded retry and recovery")
}

private func lateFeedCases() throws {
    for duringAttach in [true, false] {
        let script = Script()
        let feed = try Feed(policy: Profile.load(), makePort: { script })
        feed.advance(at: 0)
        if duringAttach {
            script.send([.connected], to: feed, at: 1_200 * ms)
        } else {
            script.send([.connected], to: feed, at: 1)
            feed.advance(at: 2)
            script.send([.observation(example(4), ReadCost())], to: feed, at: 2 + 1_500 * ms)
        }
        try check(
            feed.health.lastFailure == .timeout && feed.health.retiring && feed.descriptor == nil
                && feed.desk.pending == nil && feed.desk.version == nil && feed.completions == 1,
            "deadline race accepted a late frame")
        feed.stop(at: 2 * sec)
        feed.joinRetirement()
        feed.advance(at: 20 * sec)
        try check(script.stops == 1 && script.attaches == 1 && feed.deadline == nil, "restart after stop")
    }

    let script = Script()
    let feed = try Feed(policy: Profile.load(), makePort: { script })
    feed.advance(at: 0)
    script.send([.connected], to: feed, at: 1)
    feed.advance(at: 2)
    feed.stop(at: 3)
    feed.stop(at: 4)
    feed.joinRetirement()
    try check(
        script.stops == 1 && feed.desk.pending == nil && feed.health.lastFailure == .interrupted
            && !feed.health.retiring, "shutdown left pending work")
}
