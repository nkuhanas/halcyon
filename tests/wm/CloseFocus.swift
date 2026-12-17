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
        try tx.apply(.gone(prior))
        watch.departed(prior, hidden: false)
        check(tx.desk.selected == 11 && tx.desk.visible == [3, 11])
        check(!CursorFocus.accepts(other, in: tx.desk, pointer: stationary, enabled: true))
        check(CloseFocus(after: tx.desk, pointer: across, sequence: key, now: ms) == nil)
        let pending = CloseFocus(after: tx.desk, pointer: stationary, sequence: key, now: ms)!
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
            check(decision(stationary, other, hit, 105) == .restore(sibling))
            // Reflow may bring a different tile under the stationary cursor.
            let under = tx.desk.members.first { $0 != sibling && tx.desk.home($0) == Slot.id(11) } ?? sibling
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
    check(CloseFocus(after: single.desk, pointer: across, sequence: 1, now: ms) == nil)
    print("PASS · cursor focus 11 vs 3, three consecutive closes, stationary and late fallback, empty slot, newer intent and no other-display writes")
}
