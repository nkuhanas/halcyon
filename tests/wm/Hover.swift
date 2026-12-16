import Foundation
import OwnerDesktop
import WindowPlanner
import WindowSession

func checkHover() throws {
    let ms: UInt64 = 1_000_000
    let r = try Rig()
    let map = HoverMap(r.desk)
    check(map[r.a.alias] == r.a && map[r.b.alias] == r.b && map[r.d.alias] == r.d)
    check(map[0] == nil && map[999] == nil && map[r.c.alias] == nil)
    var hover = HoverState()
    // The previous 100 ms sampling loop continually postponed focus
    // while travelling within one window, even for an entire second.
    var previousDue: UInt64?
    var previousFired = false
    var visits = [UInt64]()
    for step in 0...1000 {
        let now = UInt64(step) * ms
        if step.isMultiple(of: 100) {
            previousDue = now + 100 * ms
            previousFired = previousFired || previousDue! <= now
        }
        hover.moved(at: now)
        if let due = hover.deadline, now >= due {
            if hover.needsSample { hover.visit(r.b, at: now) }
            if hover.take(at: now, hit: r.b.alias) != nil { visits.append(now) }
        }
    }
    check(!previousFired && visits == [32 * ms])

    // New movement in a post-key shield survives until its actual
    // deadline, even if the pointer never moves another pixel.
    hover.reset()
    // A parked cursor on another screen receives a move notification
    // during navigation, without a change of physical coordinates.
    hover.moved(at: 0)
    hover.stationary(at: 0)
    check(hover.deadline == nil && hover.take(at: 32 * ms, hit: r.d.alias) == nil)
    hover.visit(r.b, at: ms)
    check(hover.take(at: 32 * ms, hit: r.b.alias) == nil)
    let held = hover.take(at: 33 * ms, hit: r.b.alias)!
    hover.postpone(held, until: 300 * ms)
    check(hover.take(at: 299 * ms, hit: r.b.alias) == nil)
    check(hover.take(at: 300 * ms, hit: r.b.alias) == held)
    check(hover.take(at: 301 * ms, hit: r.b.alias) == nil)
    hover.visit(r.d, at: 302 * ms)
    hover.postpone(held, until: 303 * ms)
    check(hover.deadline == 334 * ms)
    // Menu or other untracked overlapping surface became the real hit.
    check(hover.take(at: 335 * ms, hit: 999) == nil && hover.deadline == nil)
    hover.visit(r.a, at: 400 * ms)
    hover.visit(r.b, at: 417 * ms)
    check(hover.take(at: 433 * ms, hit: r.b.alias) == nil)
    hover.visit(nil, at: 440 * ms)
    check(hover.take(at: 455 * ms, hit: r.b.alias) == nil)
    hover.visit(r.b, at: 460 * ms)
    hover.reset()
    hover.postpone(held, until: 470 * ms)
    check(hover.deadline == nil && hover.take(at: 499 * ms, hit: r.b.alias) == nil)
    hover.visit(r.b, at: 500 * ms)
    check(hover.take(at: 1000 * ms, hit: r.b.alias) == nil)

    for bits in 0..<64 {
        let allowed = held.permits(hit: bits & 1 == 0 ? r.b.alias : r.a.alias,
                                   at: (bits & 2 == 0 ? 500 : 501) * ms,
                                   intentUnchanged: bits & 4 == 0,
                                   pointerUnchanged: bits & 8 == 0,
                                   local: bits & 16 == 0, buttons: bits & 32)
        check(allowed == (bits == 0))
    }
    // Simulate motion over two exposed tiles. Even newly observed
    // manual geometry drift does not grant a resize on a focus notice.
    let sink = Simulation()
    sink.frames = r.frames
    let tx = Transactions(r.desk, sink)
    try tx.apply(.acquire)
    sink.frames[r.a] = Rect(20, 40, 501, 690)
    let original = sink.frames
    let sent = sink.submitted
    for w in [r.b, r.d, r.a] {
        let result = try tx.apply(.noticed(w))
        check(result.changed == 0 && tx.desk.selection == w && sink.frames == original)
        check(tx.desk.visible == [1, 11] && sink.submitted == sent)
    }
    try tx.apply(.owner(OwnerIntent(.solo, target: r.a)))
    check(HoverMap(tx.desk)[r.b.alias] == nil)
    try tx.apply(.owner(OwnerIntent(.solo, target: r.a)))
    sink.frames[r.b] = nil
    try tx.apply(.gone(r.b))
    check(!tx.desk.exposed(held.window))
    let reused = ManagedWindow(id: r.window(99).id, alias: r.b.alias, process: r.b.process + 1, birth: r.b.birth + 1)
    sink.frames[reused] = Rect(100, 200, 320, 310)
    try tx.apply(.arrived(reused, 1, Placement(anchor: r.a.id), floating: true))
    check(HoverMap(tx.desk)[r.b.alias] == reused && !tx.desk.exposed(held.window))
    refuses { try tx.apply(.noticed(held.window)) }
    check(tx.desk.exposed(reused))

    var stats = HoverCosts()
    stats.current()
    stats.hold()
    stats.miss()
    for i in 1...2050 { stats.confirm(UInt64(i)) }
    let summary = stats.summary
    check(summary.entryToFocusNS?.max == 2048 && summary.omitted == 2 && summary.verified == 2048)
    check(summary.alreadyFocused == 1 && summary.withheld == 1 && summary.unconfirmed == 1)
    let terminal = Progress.finished(WriterReceipt(writes: 0, frames: 1, hover: summary))
    let packet = try Wire.encode(terminal)
    let decode = try JSONDecoder().decode(Progress.self, from: packet)
    check(decode == terminal)
    print("PASS · hover follows entry during motion, survives focus shield, 64 dispatch fences, no hover frame writes")
}
