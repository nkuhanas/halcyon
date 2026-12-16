import OwnerDesktop
import WindowPlanner
import WindowSession

func checkCloseLaunch() throws {
    typealias Presence = Departures.Evidence
    let ms: UInt64 = 1_000_000
    let invisible = Presence.classify(conflict: false, visible: false, ownerEnded: false, invalid: false, matched: false)!
    check(invisible == .offstage)
    let quit = Presence.classify(conflict: false, visible: false, ownerEnded: true, invalid: false, matched: false)!
    check(quit == .absent)
    check(Presence.classify(conflict: false, visible: false, ownerEnded: false, invalid: true, matched: false) == .absent)
    check(Presence.classify(conflict: true, visible: false, ownerEnded: true, invalid: true, matched: false) == .reused)
    check(Presence.classify(conflict: false, visible: true, ownerEnded: true, invalid: false, matched: false) == .settling)
    check(Presence.classify(conflict: false, visible: true, ownerEnded: false, invalid: false, matched: true) == nil)
    let rig = try Rig()
    var staggered = Departures()
    _ = try staggered.inspect([rig.a: .settling], now: 0)
    _ = try staggered.inspect([rig.a: quit, rig.b: .settling], now: 640 * ms)
    _ = try staggered.inspect([rig.a: quit, rig.b: invisible], now: 652 * ms)
    check(try staggered.inspect([rig.a: quit, rig.b: invisible], now: 742 * ms)
        == .suspend([rig.b], retiring: [rig.a], since: 0))

    for fold in [false, true] {
        for slot in [8, 18] {
            for paused in [false, true] {
                let rig = try Rig(fold: fold)
                let sink = Simulation()
                sink.frames = rig.frames
                let tx = Transactions(rig.desk, sink)
                try tx.apply(.acquire)
                _ = try tx.navigate(slot, current: { true })
                let inbox = OwnerInbox()
                let empty = FocusStamp(nil, activation: 1)
                check(inbox.offer(.launch(.yazi), at: 0, pointer: nil, focus: empty, home: slot))
                let first = inbox.take()!
                check(first.mayLaunch(in: tx.desk, focused: nil, activation: 1,
                                      localReceiver: true, latest: inbox.intent, now: ms))
                let yazi = rig.window(15)
                sink.frames[yazi] = Rect(90, 90, 860, 570)
                _ = try tx.placeLaunch(yazi, slot: slot, hint: Placement())
                try tx.apply(.noticed(yazi))
                let held = try SuspendedHome(yazi, in: tx.desk)
                let prior = FocusStamp(yazi, activation: 2)
                var losses = Departures()
                _ = try losses.inspect([yazi: .settling], now: 200 * ms)
                check(inbox.offer(.launch(.ghostty), at: 210 * ms, pointer: nil, focus: prior, home: slot))
                let terminal = inbox.take()!
                inbox.waitForObservation(terminal, now: 220 * ms)
                for _ in 0..<84 {
                    inbox.observed(ready: false)
                    check(inbox.waiting && inbox.take() == nil)
                }
                // One stale CG row can outlive a closed process, or an app
                // can remain offstage. Only the latter can regain its home.
                let evidence = paused ? invisible : quit
                _ = try losses.inspect([yazi: evidence], now: 240 * ms)
                let final = try losses.inspect([yazi: evidence], now: 335 * ms)
                if paused { check(final == .suspend([yazi], retiring: [], since: 200 * ms)) }
                else { check(final == .retire([yazi], since: 200 * ms)) }
                sink.frames[yazi] = nil
                try tx.apply(.gone(yazi))
                check(tx.desk.selected == slot && tx.desk.selection == nil)
                inbox.observed()
                let released = inbox.take()!
                check(released.sequence == terminal.sequence && inbox.take() == nil)
                func permitted(_ activation: UInt64, _ receiver: Bool, _ time: UInt64) -> Bool {
                    released.mayLaunch(in: tx.desk, focused: nil, activation: activation,
                                       localReceiver: receiver, latest: inbox.intent, now: time * ms)
                }
                check(permitted(2, false, 340) && permitted(3, true, 341))
                check(!permitted(3, false, 350) && !permitted(3, true, 910))
                let new = rig.window(16)
                sink.frames[new] = Rect(160, 110, 430, 210)
                _ = try tx.placeLaunch(new, slot: slot, hint: Placement())
                check(tx.desk.selected == slot && tx.desk.exposed(new))
                check(!permitted(3, true, 420))
                if paused {
                    _ = try tx.navigate(10, current: { true })
                    let returned = ManagedWindow(id: rig.window(17).id, alias: yazi.alias,
                                                 process: yazi.process, birth: yazi.birth)
                    refuses { _ = try held.returning(yazi, sameHandle: true) }
                    refuses { _ = try held.returning(returned, sameHandle: false) }
                    let reused = ManagedWindow(id: returned.id, alias: yazi.alias,
                                               process: yazi.process, birth: yazi.birth + 1)
                    refuses { _ = try held.returning(reused, sameHandle: true) }
                    sink.frames[returned] = Rect(150, 150, 300, 300)
                    let resumed = try tx.apply(held.returning(returned, sameHandle: true))
                    check(resumed.attention == nil && tx.desk.selected == 10)
                    // On two panels, selecting 10 leaves 18 visible on the other one.
                    check(tx.desk.home(returned) == Slot.id(slot))
                    check(tx.desk.exposed(returned) == (!fold && slot == 18))
                    check(!tx.desk.members.contains(yazi))
                }
                check(inbox.offer(.launch(.ghostty), at: 500 * ms, pointer: nil, focus: empty, home: slot))
                let cancelled = inbox.take()!
                inbox.waitForObservation(cancelled, now: 505 * ms)
                check(inbox.offer(.workspace(1), at: 510 * ms, pointer: nil, focus: empty))
                inbox.observed()
                check(inbox.take()?.destination == 1 && inbox.take() == nil)
                check(!cancelled.mayLaunch(in: tx.desk, focused: nil, activation: 1,
                                           localReceiver: true, latest: inbox.intent, now: 520 * ms))
            }
        }
    }
    print("PASS · 8 Yazi close → terminal paths, stale CG, independent exits, same-handle restoration, no stale launch")
}
