import DesktopCore
import OwnerDesktop
import WindowPlanner
import WindowSession

func checkDepartures() throws {
    let ms: UInt64 = 1_000_000
    let r = try Rig()
    let a = r.a, b = r.b
    var loss = Departures()
    let origin: UInt64 = 55 * ms
    var paused = Departures()
    _ = try paused.inspect([a: .settling], now: 0)
    paused.pause()
    check(paused.pending == [a])
    check(try paused.inspect([a: .absent], now: 3600 * ms) == .wait(until: 3610 * ms))
    check(try paused.inspect([a: .absent], now: 3610 * ms) == .retire([a], since: 3600 * ms))
    let gate = OwnerInbox()
    check(gate.offer(.workspace(10), at: 0, pointer: nil, focus: FocusStamp(nil, activation: 1)))
    let request = gate.take()!
    gate.waitForObservation(request, now: ms)
    for tick: UInt64 in 2...84 {
        check(gate.awaitingNavigation(request.sequence))
        check(gate.observed(sequence: request.sequence, slot: nil, activation: 1, now: tick * ms,
                            ready: false) == .suppress)
        check(gate.take() == nil)
    }
    check(gate.counts.deferred == 1)
    check(gate.observed(sequence: request.sequence, slot: nil, activation: 1, now: 1200 * ms,
                        ready: true) == .suppress)
    check(gate.take() == nil && !gate.waiting && gate.counts.withheld == 1)
    // AX first or CG first can both leave one source reporting the
    // old handle. Disagreement alone is never removal authority.
    check(try loss.inspect([a: .settling], now: origin) == .wait(until: 67 * ms))
    check(try loss.inspect([a: .absent], now: 90 * ms) == .wait(until: 100 * ms))
    check(try loss.inspect([a: .absent], now: 99 * ms) == .wait(until: 100 * ms))
    check(try loss.inspect([a: .absent], now: 100 * ms) == .retire([a], since: origin))
    check(try loss.inspect([:], now: 102 * ms) == .stable)
    check(try loss.inspect([b: .absent], now: 110 * ms) == .wait(until: 120 * ms))
    check(try loss.inspect([:], now: 120 * ms) == .stable)
    check(try loss.inspect([b: .absent], now: 121 * ms) == .wait(until: 131 * ms))
    check(try loss.inspect([b: .settling], now: 125 * ms) == .wait(until: 137 * ms))
    check(try loss.inspect([b: .absent], now: 131 * ms) == .wait(until: 141 * ms))
    do {
        _ = try loss.inspect([b: .reused], now: 140 * ms)
        fatalError("replacement inherited a withdrawn lease")
    } catch TrialError.reusedWindow {}
    loss = Departures()
    _ = try loss.inspect([a: .settling], now: origin)
    do {
        _ = try loss.inspect([a: .settling], now: origin + 650 * ms)
        fatalError("a minimized or unresponsive target was forgotten")
    } catch TrialError.unsettledWindow {}

    for fold in [true, false] {
        let r = try Rig(fold: fold)
        let sink = Simulation()
        sink.frames = r.frames
        let tx = Transactions(r.desk, sink)
        try tx.apply(.acquire)
        let untouched = sink.frames
        // Multiple launches into a real planner tree, then two different
        // application lifetimes vanish before the next stable snapshot.
        let x = r.window(21)
        let y = ManagedWindow(id: r.window(22).id, alias: 22, process: 2049, birth: 640)
        for w in [x, y] {
            sink.frames[w] = Rect(100, 100, 310, 310)
            try tx.apply(.arrived(w, 1, Placement(anchor: a.id), floating: false))
            try tx.apply(.noticed(w))
        }
        check(tx.visibleSplits == 2 && tx.desk.selection == y)
        let commits = tx.commits, writes = tx.writes
        sink.frames[x] = nil
        // The owner changed focus inside a closing animation. No dispatch
        // or ledger change may precede a complete surviving census.
        refuses { try tx.apply(.noticed(b)) }
        check(!tx.uncertain && tx.commits == commits && tx.writes == writes)
        var closing = Departures()
        _ = try closing.inspect([x: .absent], now: 2 * ms)
        sink.frames[y] = nil
        check(try closing.inspect([x: .absent, y: .absent], now: 12 * ms) == .wait(until: 22 * ms))
        guard case .retire(let group, _) = try closing.inspect([x: .absent, y: .absent], now: 22 * ms)
        else { fatalError("two independent missing cuts never converged") }
        refuses { try tx.apply(.gone(x)) }
        refuses { try tx.apply(.departed([])) }
        refuses { try tx.apply(.departed([x, r.window(777)])) }
        let result = try tx.apply(.departed(group))
        check(tx.commits == commits + 1 && result.changed == 1 && result.attention == nil)
        check(tx.desk.members == r.desk.members && sink.frames == untouched)
        check(!tx.uncertain && tx.desk.selection != x && tx.desk.selection != y)
        try tx.apply(.owner(OwnerIntent(.workspace(11))))
        try tx.apply(.owner(OwnerIntent(.workspace(1))))
        let z = r.window(23)
        sink.frames[z] = Rect(250, 240, 440, 340)
        try tx.apply(.arrived(z, 1, Placement(anchor: a.id), floating: false))
        check(tx.visibleSplits == 3 && tx.desk.exposed(z))
        // Unknown effects from a failed reflow must stay terminal.
        sink.frames[z] = nil
        sink.trip = sink.submitted + 1
        sink.fault = .drop
        refuses { try tx.apply(.gone(z)) }
        let sent = sink.submitted
        refuses { try tx.apply(.gone(z)) }
        check(tx.uncertain && sink.submitted == sent)
    }
    print("PASS · closing animation, stale focus, fast batch close, reopen, no replay after partial reflow")
}
