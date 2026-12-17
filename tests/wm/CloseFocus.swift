import DesktopCore
import OwnerDesktop
import WindowPlanner
import WindowSession

func checkCloseFocus() throws {
    let ms: UInt64 = 1_000_000
    var rig = try Rig()
    let other = rig.window(5)
    try rig.finish(.acquire)
    try rig.key(.workspace(3))
    rig.frames[other] = rig.screens[0].work
    try rig.finish(.arrived(other, 3, Placement(), floating: false))
    try rig.key(.workspace(11))
    for id in [rig.window(6), rig.window(7)] {
        rig.frames[id] = rig.screens[1].work
        try rig.finish(.arrived(id, 11, Placement(), floating: false))
    }
    let sink = Simulation()
    sink.frames = rig.frames
    sink.sequence = rig.seq + 1
    let tx = Transactions(rig.desk, sink)
    try tx.apply(.owner(OwnerIntent(.workspace(11))))
    let stationary = PointerSample(-1910, 80, on: rig.screens[1].panel.id, at: ms)
    let across = PointerSample(500, 300, on: rig.screens[0].panel.id, at: ms)
    let alias = DisplayID(session: rig.session, epoch: 2, generation: 2)
    let stale = PointerSample(-1910, 80, on: alias, at: ms)
    var watch = CloseWatch()
    let original = sink.frames[other]
    for n in 1...3 {
        let key = UInt64(n)
        let prior = tx.desk.selection!
        check(tx.desk.home(prior) == Slot.id(11) && tx.desk.exposed(other))
        check(!CursorFocus.accepts(other, in: tx.desk, pointer: stationary, enabled: true))
        check(CursorFocus.accepts(other, in: tx.desk, pointer: across, enabled: true))
        check(CursorFocus.accepts(other, in: tx.desk, pointer: stationary, enabled: false))
        check(CursorFocus.accepts(prior, in: tx.desk, pointer: stationary, enabled: true))
        watch.sent(prior, in: 11, reply: n != 2, now: ms, sequence: key)
        check(!watch.superseded(prior, by: key) && watch.superseded(prior, by: key + 1))
        sink.frames[prior] = nil
        let detached = try tx.apply(.gone(prior))
        let layout = detached.reflow!
        check(layout.frames == sink.frames && layout.sequence == tx.desk.lastSequence)
        watch.departed(prior, hidden: false)
        check(tx.desk.selected == 11 && tx.desk.visible == [3, 11])
        check(!CursorFocus.accepts(other, in: tx.desk, pointer: stationary, enabled: true))
        check(CloseFocus(after: tx.desk, reflow: layout, pointer: across, sequence: key, now: ms) == nil)
        let pending = CloseFocus(after: tx.desk, reflow: layout, pointer: stationary, sequence: key, now: ms)!
        let old = FrameSample(sequence: layout.sequence - 1, tick: layout.tick, frames: layout.frames)
        check(CloseFocus(after: tx.desk, reflow: old, pointer: stationary, sequence: key, now: ms) == nil)
        check(CloseFocus(after: tx.desk, reflow: nil, pointer: stationary, sequence: key, now: ms) == nil)
        let sibling = tx.desk.selection
        let hit = sibling?.alias ?? 0
        func decision(_ point: PointerSample?, _ current: ManagedWindow?, _ alias: UInt64, _ delay: UInt64 = 1,
                      newer: Bool = false, local: Bool = true, buttons: Int = 0) -> CloseFocus.Step {
            pending.next(in: tx.desk, pointer: point, hit: alias, actual: current, sequence: newer ? key + 1 : key,
                         now: ms + delay * ms, local: local, buttons: buttons)
        }
        check(decision(across, other, hit) == .finished)
        check(decision(nil, other, hit) == .finished)
        check(decision(stale, other, hit) == .finished)
        check(decision(stationary, other, hit, newer: true) == .finished)
        check(decision(stationary, other, hit, local: false) == .finished)
        check(decision(stationary, other, hit, buttons: 1) == .finished)
        check(decision(stationary, other, hit, 300) == .finished)
        check(decision(stationary, nil, hit) == .wait(33 * ms))
        check(decision(stationary, sibling, hit, 32) == .wait(101 * ms))
        check(decision(stationary, nil, hit, 100) == .wait(201 * ms))
        check(decision(stationary, nil, hit, 200) == .finished)
        let before = sink.submitted
        if let sibling {
            check(n < 3)
            check(decision(stationary, other, other.alias) == .wait(33 * ms))
            check(decision(stationary, other, prior.alias) == .wait(33 * ms))
            check(decision(stationary, other, 0) == .wait(33 * ms))
            let home = tx.desk.members.filter { tx.desk.home($0) == Slot.id(11) }
            let under = home.first { pending.covers($0, at: stationary, now: ms) }!
            check(decision(stationary, other, under.alias, 105) == .restore(under))
            // A same-display focus fallback can still be the wrong sibling.
            // An old hit must wait until it agrees with the committed cut.
            for id in home {
                let frame = layout.frames[id]!
                let sample = PointerSample(frame.x + 1, frame.y + 1, on: stationary.display, at: ms)
                check(pending.covers(id, at: sample, now: ms))
                check(decision(sample, other, id.alias) == .restore(id))
                for wrong in home where wrong != id {
                    check(decision(sample, wrong, wrong.alias) == .wait(33 * ms))
                    check(decision(sample, wrong, id.alias, 32) == .restore(id))
                    check(decision(sample, wrong, id.alias, 32, newer: true) == .finished)
                    check(decision(sample, wrong, id.alias, 32, buttons: 1) == .finished)
                }
                if id == sibling { check(decision(sample, id, id.alias) == .wait(33 * ms)) }
                else { check(decision(sample, id, id.alias) == .restore(id)) }
            }
            check(decision(stationary, other, under.alias) == .restore(under))
            check(try tx.notice(under, current: { true }))
            check(tx.desk.selection == under && tx.desk.selected == 11)
            check(decision(stationary, other, hit) == .finished)
            watch.focused(verified: true, submitted: true)
        } else {
            check(n == 3 && decision(stationary, other, 0) == .receive)
        }
        check(sink.submitted == before && sink.frames[other] == original)
    }
    watch.focused(verified: false, submitted: false)
    watch.focused(verified: false, submitted: true)
    check(watch.counts.focusReturned == 2 && watch.counts.focusWithheld == 1 && watch.counts.focusUnconfirmed == 1)
    check(watch.counts.removed == 3 && watch.counts.pending == 0)
    check(try tx.navigate(3, current: { true }) != nil)
    check(tx.desk.selected == 3 && tx.desk.selection == other)
    var single = try Rig(fold: true)
    try single.finish(.acquire)
    check(CloseFocus(after: single.desk, reflow: nil, pointer: across, sequence: 1, now: ms) == nil)
    let newcomer = single.window(5)
    single.frames[newcomer] = Rect(80, 100, 700, 350)
    try single.finish(.arrived(newcomer, 1, Placement(), floating: false))
    let closed = single.frames[newcomer]!
    let cursor = PointerSample((closed.x + closed.width / 2) * 2, (closed.y + closed.height / 2) * 2,
                               on: across.display, at: ms)
    let local = Simulation()
    local.sequence = single.seq + 1
    local.frames = single.frames
    local.frames[newcomer] = nil
    let folded = Transactions(single.desk, local)
    let result = try folded.apply(.gone(newcomer))
    let after = CloseFocus(after: folded.desk, reflow: result.reflow, pointer: across, sequence: 1, now: ms)!
    // Keep the exact point that used to be inside the closed window.
    // An old front-to-back list can still report that retired number.
    let expanded = [single.a, single.b].filter { after.covers($0, at: cursor, now: ms) }
    check(expanded.count == 1)
    let survivor = expanded[0], wrong = survivor == single.a ? single.b : single.a
    check(single.frames[survivor] != local.frames[survivor])
    check(after.next(in: folded.desk, pointer: cursor, hit: newcomer.alias, actual: wrong, sequence: 1,
                     now: 2 * ms, local: true, buttons: 0) == .wait(33 * ms))
    check(after.next(in: folded.desk, pointer: cursor, hit: survivor.alias, actual: wrong, sequence: 1,
                     now: 33 * ms, local: true, buttons: 0) == .restore(survivor))
    let rect = local.frames[single.b]!
    let scale = single.screens[0].panel.scale
    let inside = PointerSample(rect.x * scale, rect.y * scale, on: across.display, at: ms)
    let outside = PointerSample(rect.x * scale - 1, rect.y * scale, on: across.display, at: ms)
    check(after.covers(single.b, at: inside, now: ms) && !after.covers(single.b, at: outside, now: ms))
    check(!after.covers(single.b, at: inside, now: 301 * ms))
    check(after.next(in: folded.desk, pointer: inside, hit: single.b.alias, actual: single.a, sequence: 1,
                     now: 2 * ms, local: true, buttons: 0) == .restore(single.b))
    print("PASS · post-reflow hit wins over a same-display sibling, 2× boundary, stale hit waits, stale frame rejected")
    print("PASS · cursor focus 11 vs 3, three consecutive closes, stationary and late fallback, empty slot, newer intent and no other-display writes")
}
