import Foundation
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
    try checkWaitingLaunch()
    try checkOverlappingLaunch()
    try checkEmptyLaunch()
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
                                      localReceiver: true, latest: inbox.intent, now: ms, streamReserved: false))
                check(!first.mayLaunch(in: tx.desk, focused: nil, activation: 1, localReceiver: true,
                                       latest: inbox.intent, now: ms, streamReserved: true))
                let yazi = rig.window(15)
                sink.frames[yazi] = Rect(90, 90, 860, 570)
                _ = try tx.placeArrival(yazi, slot: slot, hint: Placement())
                try tx.apply(.noticed(yazi))
                let held = try SuspendedHome(yazi, in: tx.desk)
                let prior = FocusStamp(yazi, activation: 2)
                var losses = Departures()
                _ = try losses.inspect([yazi: .settling], now: 200 * ms)
                check(inbox.offer(.launch(.ghostty), at: 210 * ms, pointer: nil, focus: prior, home: slot))
                let terminal = inbox.take()!
                inbox.waitForObservation(terminal, now: 220 * ms)
                for _ in 0..<84 {
                    check(inbox.observed(sequence: terminal.sequence, slot: nil, activation: 2,
                                         now: 230 * ms, ready: false) == .railOnly)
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
                try tx.apply(.departed([yazi]))
                check(tx.desk.selected == slot && tx.desk.selection == nil)
                // The controller must publish the closing observation even
                // though it had held the terminal. It can now protect this
                // empty slot with the local key receiver.
                check(inbox.observed(sequence: terminal.sequence, slot: tx.desk.selected, activation: 2,
                                     now: 335 * ms, ready: true) == .normal)
                let released = inbox.take()!
                check(released.sequence == terminal.sequence && inbox.take() == nil)
                func permitted(_ activation: UInt64, _ receiver: Bool, _ time: UInt64) -> Bool {
                    released.mayLaunch(in: tx.desk, focused: nil, activation: activation,
                                       localReceiver: receiver, latest: inbox.intent, now: time * ms, streamReserved: false)
                }
                check(permitted(2, false, 340) && permitted(3, true, 341))
                check(!permitted(3, false, 350) && !permitted(3, true, 910))
                let new = rig.window(16)
                sink.frames[new] = Rect(160, 110, 430, 210)
                _ = try tx.placeArrival(new, slot: slot, hint: Placement())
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
                check(inbox.observed(sequence: cancelled.sequence, slot: slot, activation: 1,
                                     now: 520 * ms, ready: true) == .suppress)
                check(inbox.take()?.destination == 1 && inbox.take() == nil)
                check(!cancelled.mayLaunch(in: tx.desk, focused: nil, activation: 1,
                                           localReceiver: true, latest: inbox.intent, now: 520 * ms, streamReserved: false))
                check(inbox.launchInput?.received == 3 && inbox.launchInput?.deferred == 2)
                check(inbox.launchInput?.displaced == 1 && inbox.launchInput?.expired == 0)
            }
        }
    }
    print("PASS · 8 Yazi close → terminal paths, stale CG, independent exits, same-handle restoration, no stale launch")
}

private func checkWaitingLaunch() throws {
    let ms: UInt64 = 1_000_000
    let prior = FocusStamp(Rig.make(2), activation: 12)
    for changed in [false, true] {
        for elapsed: UInt64 in [699, 700, 701] {
            let inbox = OwnerInbox()
            check(inbox.launchInput == nil)
            check(inbox.offer(.launch(.ghostty), at: ms, pointer: nil, focus: prior, home: 9))
            let request = inbox.take()!
            inbox.waitForObservation(request, now: 2 * ms)
            check(!inbox.offer(.launch(.ghostty), at: 3 * ms, pointer: nil, focus: prior, home: 9))
            check(inbox.observed(sequence: request.sequence - 1, slot: 9, activation: 12, now: 4 * ms,
                                 ready: true) == .suppress)
            check(inbox.waiting && !inbox.ready)
            let result = inbox.observed(sequence: request.sequence, slot: 9, activation: changed ? 13 : 12,
                                        now: (elapsed + 1) * ms, ready: true)
            check(result == (changed || elapsed >= 700 ? .railOnly : .normal))
            check(!inbox.waiting && (inbox.take() != nil) == (elapsed < 700))
            check(inbox.take() == nil)
            var launches = LaunchCounts()
            launches.input = inbox.launchInput
            check(launches.input?.received == 2 && launches.input?.busy == 1)
            check(launches.input?.expired == (elapsed >= 700 ? 1 : 0))
            let message = Progress.sample(WriterReceipt(writes: 0, frames: 1, launches: launches))
            let raw = try Wire.encode(message)
            check(try JSONDecoder().decode(Progress.self, from: raw) == message)
            let text = String(decoding: raw, as: UTF8.self)
            check(!text.contains("ghostty") && !text.contains("activation") && !text.contains("alias"))
        }
    }
    let old = Data(#"{"requested":2,"started":1,"placed":1}"#.utf8)
    check(try JSONDecoder().decode(LaunchCounts.self, from: old).input == nil)
    print("PASS · delayed launch publication, activation changes, exact expiry, duplicate input and old receipts")
}

private func checkOverlappingLaunch() throws {
    let ms: UInt64 = 1_000_000
    var r = try Rig(fold: true)
    try r.finish(.acquire)
    let inbox = OwnerInbox()
    let stamp = FocusStamp(r.a, activation: 1)
    check(inbox.offer(.workspace(10), at: 0, pointer: nil, focus: stamp))
    let nav = inbox.take()!
    check(inbox.offer(.launch(.yazi), at: 10 * ms, pointer: nil, focus: stamp, home: nav.destination))
    try r.key(.workspace(10))
    inbox.finish(nav, verified: true)
    let first = inbox.take()!
    func permits(_ command: Sample, _ local: Bool, _ focused: ManagedWindow?, _ activation: UInt64,
                 _ at: UInt64, stream: Bool = false) -> Bool {
        command.mayLaunch(in: r.desk, focused: focused, activation: activation, localReceiver: local,
                          latest: inbox.intent, now: at * ms, streamReserved: stream)
    }
    check(permits(first, true, nil, 2, 88) && !permits(first, false, nil, 2, 88))

    // The receiver activates a turn late, or a previous launch has not yet
    // published its first window. Hold only one command at its original age.
    let empty = FocusStamp(nil, activation: 2)
    check(inbox.offer(.launch(.ghostty), at: 100 * ms, pointer: nil, focus: empty, home: 10))
    let next = inbox.take()!
    check(permits(next, true, nil, 3, 101))
    check(!permits(next, false, nil, 3, 101) && !permits(next, true, nil, 2, 101, stream: true))
    inbox.waitForObservation(next, now: 105 * ms)
    for tick: UInt64 in 110..<410 {
        check(inbox.observed(sequence: next.sequence, slot: 10, activation: 2, now: tick * ms, ready: true,
                             launchReady: false) == .railOnly)
        check(inbox.take() == nil)
    }
    check(inbox.launchInput?.deferred == 1 && !inbox.awaitingNavigation(next.sequence))
    let other = r.window(50)
    r.frames[other] = Rect(200, 100, 400, 440)
    try r.finish(.arrived(other, 10, Placement(), floating: false))
    check(inbox.observed(sequence: next.sequence, slot: 10, activation: 2, now: 412 * ms,
                         ready: true, launchReady: true) == .normal)
    check(inbox.take()?.sequence == next.sequence && inbox.take() == nil)
    check(permits(next, false, other, 2, 415))
    check(!permits(next, false, other, 3, 415))
    check(!permits(next, false, other, 2, 800))
    check(inbox.offer(.workspace(3), at: 450 * ms, pointer: nil, focus: empty))
    check(!permits(next, false, other, 2, 451))
    try r.key(.workspace(3))
    check(!permits(next, true, nil, 2, 499))
    print("PASS · in-flight selection, empty receiver activation, 300 pending-launch cuts, scoped dispatch and expiry")
}

// The app before an empty workspace can stay in front: parked, on the other
// display, or with no managed window at all. Every launch chord still works.
private func checkEmptyLaunch() throws {
    let ms: UInt64 = 1_000_000
    for app in Destination.allCases {
        for fold in [false, true] {
            var r = try Rig(fold: fold)
            try r.finish(.acquire)
            let slot = fold ? 10 : 18
            try r.key(.workspace(slot))
            check(r.desk.selection == nil)
            let inbox = OwnerInbox()
            check(inbox.offer(.launch(app), at: 0, pointer: nil, focus: FocusStamp(nil, activation: 4), home: slot))
            let sample = inbox.take()!
            func permits(_ focused: ManagedWindow?, _ activation: UInt64) -> Bool {
                sample.mayLaunch(in: r.desk, focused: focused, activation: activation, localReceiver: false,
                                 latest: inbox.intent, now: ms, streamReserved: false)
            }
            check(permits(r.a, 4) && permits(r.b, 4) && permits(nil, 4))
            // Another app came forward after the key.
            check(!permits(r.a, 5) && !permits(nil, 5))
        }
    }
    print("PASS · every launch chord on an empty workspace with the previous app still in front")
}
