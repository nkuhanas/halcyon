import Dispatch
import OwnerDesktop
import WindowPlanner
import WindowSession

private func press(_ inbox: OwnerInbox, _ slot: Int, _ generation: UInt64 = 0) {
    let focus = FocusStamp(nil, activation: generation)
    check(inbox.offer(.workspace(slot), at: 1, pointer: nil, focus: focus))
}

private func start(_ rig: Rig) throws -> (Simulation, Transactions) {
    let sink = Simulation()
    sink.frames = rig.frames
    sink.sequence = rig.seq + 1
    let tx = Transactions(rig.desk, sink)
    try tx.apply(.owner(OwnerIntent(.workspace(rig.desk.selected))))
    return (sink, tx)
}

private func finish(_ inbox: OwnerInbox, _ tx: Transactions, _ slot: Int) throws {
    let latest = inbox.take()!
    check(latest.destination == slot && inbox.current(latest.sequence))
    let outcome = try tx.navigate(slot, current: { inbox.current(latest.sequence) })
    inbox.finish(latest, verified: outcome != nil)
    check(outcome != nil && tx.desk.selected == slot && !tx.uncertain && !inbox.ready)
}

func checkNavigation() throws {
    let stamp = FocusStamp(nil, activation: 1)
    let queue = OwnerInbox()
    check(queue.offer(.close, at: 1, pointer: nil, focus: stamp))
    check(!queue.offer(.solo, at: 1, pointer: nil, focus: stamp))
    // Never let a stale window action hold the only slot against navigation.
    for i in 0..<10_000 { press(queue, i.isMultiple(of: 2) ? 1 : 10) }
    check(queue.counts.received == 10_000 && queue.counts.coalesced == 9_999)
    let last = queue.take()!
    check(last.destination == 10 && !queue.ready)
    queue.waitForObservation(last, now: 12)
    check(queue.waiting && queue.take() == nil)
    press(queue, 1)
    check(queue.observed(sequence: last.sequence, slot: 10, activation: 1, now: 13, ready: true) == .suppress)
    check(queue.take()?.destination == 1)
    queue.waitForObservation(last, now: 14)
    check(!queue.ready && !queue.waiting && queue.counts.superseded == 1)
    press(queue, 10)
    let deferred = queue.take()!
    queue.waitForObservation(deferred, now: 25)
    check(queue.observed(sequence: deferred.sequence, slot: 1, activation: 1, now: 26, ready: true) == .suppress)
    check(queue.take()?.sequence == deferred.sequence)
    queue.waitForObservation(deferred, now: 1_200_000_001)
    check(!queue.waiting && !queue.ready && queue.counts.withheld == 1)
    queue.clear()
    check(!queue.current(deferred.sequence))
    check(stamp.permits(.workspace(10), focused: Rig.make(2), activation: 2))
    check(!stamp.permits(.close, focused: Rig.make(2), activation: 2))

    var cases = 0
    for folded in [false, true] {
        for startSlot in [2, 10] {
            for final in [1, 2, 10, 11, 20] {
                for phase in 0...5 {
                    var rig = try Rig(fold: folded)
                    try rig.finish(.acquire)
                    try rig.key(.workspace(startSlot))
                    let (port, tx) = try start(rig)
                    let inbox = OwnerInbox()
                    let version = tx.desk.layout
                    let beforeWrites = port.submitted
                    press(inbox, 1)
                    let first = inbox.take()!
                    var fired = false
                    func replace() {
                        guard !fired else { return }
                        fired = true
                        press(inbox, 10, 1)
                        press(inbox, 1, 2)
                        press(inbox, final, 3)
                        check(!inbox.current(first.sequence))
                    }
                    if phase == 0 { replace() }
                    port.onRead = { confirming in
                        if phase == 1 && !confirming || phase == 4 && confirming { replace() }
                    }
                    port.beforeSend = { if phase == 5 { replace() } }
                    port.onSubmit = { _ in if phase == 3 { replace() } }
                    let old = try tx.navigate(1, current: { inbox.current(first.sequence) }) {
                        if phase == 2 { replace() }
                    }
                    port.onRead = nil
                    port.beforeSend = nil
                    port.onSubmit = nil
                    check(fired && old == nil && tx.commits == 1 && tx.desk.layout == version)
                    inbox.finish(first, verified: false)
                    check(tx.uncertain == (phase == 3 || phase == 4))
                    if phase != 4 { check(port.submitted == beforeWrites + (phase == 3 ? 1 : 0)) }
                    if tx.uncertain { refuses { try tx.apply(.owner(OwnerIntent(.solo, target: rig.a))) } }
                    try finish(inbox, tx, final)
                    try rig.key(.workspace(final))
                    check(tx.commits == 2 && port.frames == rig.frames)
                    check(tx.desk.visible == rig.desk.visible && tx.desk.members == rig.desk.members)
                    check(inbox.counts.verified == 1 && inbox.counts.superseded == 1 && inbox.counts.coalesced == 2)
                    cases += 1
                }
            }
        }
    }
    try checkSettledSelections()
    try checkRedirects()
    try checkConcurrentSwitch()
    print("PASS · \(cases) latest-destination races, 10,000 queued keys, interrupted reads and moves, no stale commit")
}

private func checkRedirects() throws {
    var rig = try Rig()
    try rig.finish(.acquire)
    try rig.key(.float, rig.a)
    let floating = Rect(24, 76, 650, 442)
    rig.frames[rig.a] = floating
    let (sink, tx) = try start(rig)
    for n in [10, 2, 11, 20, 2] {
        var keep = true
        sink.onSubmit = { _ in keep = false }
        let result = try tx.navigate(n, current: { keep })
        check(result == nil && tx.uncertain && tx.desk.selected == 1)
    }
    sink.onSubmit = nil
    _ = try tx.navigate(1, current: { true })
    check(sink.frames[rig.a] == floating && tx.desk.selected == 1 && !tx.uncertain)

    // An unrelated failure must poison even a navigation continuation.
    for fault in [Simulation.Fault.drop, .lost] {
        let (sink, tx) = try start(rig)
        let writes = sink.submitted
        sink.fault = fault
        sink.trip = writes + 1
        var latest = true
        sink.onSubmit = { _ in latest = false }
        if fault == .lost {
            refuses { _ = try tx.navigate(10, current: { latest }) }
        } else {
            let old = try tx.navigate(10, current: { latest })
            check(old == nil)
            // Same parking request with a different destination. Never replay it.
            sink.onSubmit = nil
            refuses { _ = try tx.navigate(9, current: { true }) }
            check(sink.submitted == writes + 2)
        }
        let count = sink.submitted
        refuses { _ = try tx.navigate(10, current: { true }) }
        check(sink.submitted == count && tx.uncertain)
    }
}

private func checkConcurrentSwitch() throws {
    var rig = try Rig()
    try rig.finish(.acquire)
    try rig.key(.workspace(2))
    let (sink, tx) = try start(rig)
    let inbox = OwnerInbox()
    press(inbox, 1)
    let first = inbox.take()!
    let arrived = DispatchSemaphore(value: 0)
    let ready = DispatchSemaphore(value: 0)
    DispatchQueue.global().async {
        check(arrived.wait(timeout: .now() + 3) == .success)
        press(inbox, 10, 42)
        ready.signal()
    }
    sink.onRead = { confirming in
        if confirming {
            arrived.signal()
            check(ready.wait(timeout: .now() + 3) == .success)
        }
    }
    let response = try tx.navigate(1, current: { inbox.current(first.sequence) })
    check(response == nil && tx.desk.selected == 2 && !inbox.current(first.sequence))
    sink.onRead = nil
    try finish(inbox, tx, 10)
    check(tx.desk.selected == 10 && !tx.desk.exposed(rig.a) && !tx.desk.exposed(rig.c))
}

private func checkSettledSelections() throws {
    for slot in [1, 10] {
        var rig = try Rig()
        try rig.finish(.acquire)
        try rig.key(.workspace(slot))
        let (sink, tx) = try start(rig)
        let queue = OwnerInbox()
        let version = tx.desk.layout.version
        let focus = FocusStamp(tx.desk.selection, activation: 0)
        func select(_ revision: UInt64? = nil, home: Int? = nil) -> Sample {
            check(queue.offer(.workspace(slot), at: 100, pointer: nil, focus: focus, home: home ?? slot,
                              revision: revision ?? version.revision))
            return queue.take()!
        }
        check(!tx.repeatsSelection(select(version.revision + 1)))
        check(!tx.repeatsSelection(select(home: 11)))
        let reads = sink.sequence, writes = sink.submitted, commits = tx.commits
        let before = queue.counts
        for _ in 0..<10_000 {
            let key = select()
            check(tx.repeatsSelection(key))
            queue.finish(key, verified: false, unchanged: true)
        }
        check(queue.counts.unchanged == 10_000 && queue.counts.verified == 0)
        check(queue.counts.received - before.received == 10_000 && queue.counts.withheld == 0)
        check(tx.commits == commits && tx.desk.layout.version == version)
        check(sink.sequence == reads && sink.submitted == writes && sink.frames == rig.frames)

        // Pending destination loses even when the last key repeats the current page.
        let away = slot == 1 ? 10 : 1
        press(queue, away)
        let repeated = select()
        check(!queue.ready && queue.counts.coalesced == 1 && tx.repeatsSelection(repeated))
        queue.finish(repeated, verified: false, unchanged: true, cursor: .matched)
        check(queue.counts.cursorMatched == 1 && queue.counts.unchanged == 10_001)

        // Once a write has escaped, the same visible number must repair
        // the interrupted transaction. It must not use the fast path.
        press(queue, away)
        let first = queue.take()!
        var last: Sample?
        sink.onSubmit = { _ in if last == nil { last = select() } }
        let older = try tx.navigate(away, current: { queue.current(first.sequence) })
        sink.onSubmit = nil
        check(older == nil && tx.uncertain && sink.frames != rig.frames)
        queue.finish(first, verified: false, cursor: .withheld)
        let final = last!
        check(tx.desk.selected == slot && !tx.repeatsSelection(final))
        let settled = try tx.navigate(slot, current: { queue.current(final.sequence) })
        check(settled != nil && !tx.uncertain && sink.frames == rig.frames && tx.desk.selected == slot)
        queue.finish(final, verified: true, cursor: .unconfirmed)
        check(queue.counts.superseded == 1 && queue.counts.verified == 1)
        check(queue.counts.cursorWithheld == 1 && queue.counts.cursorUnconfirmed == 1)
        check(tx.repeatsSelection(select(tx.desk.layout.version.revision)))
    }
    // A fresh worker can observe a stable but half-parked page from
    // its predecessor. Seeing the selected number is insufficient.
    let rig = try Rig()
    let sink = Simulation()
    sink.frames = rig.frames
    sink.frames[rig.c] = try rig.screens[0].park(rig.frames[rig.c]!, avoiding: rig.screens)
    sink.frames[rig.a] = try rig.screens[0].park(rig.frames[rig.a]!, avoiding: rig.screens)
    let tx = Transactions(rig.desk, sink)
    try tx.rejoin()
    let queue = OwnerInbox()
    func repeated() -> Sample {
        check(queue.offer(.workspace(1), at: 100, pointer: nil, focus: FocusStamp(tx.desk.selection, activation: 0),
                          home: 1, revision: tx.desk.layout.version.revision))
        return queue.take()!
    }
    check(!tx.repeatsSelection(repeated()) && sink.submitted == 0)
    check(try tx.navigate(1, current: { true }) != nil)
    check(!Screen.parked(sink.frames[rig.a]!, on: rig.screens) && tx.repeatsSelection(repeated()))
    print("PASS · 20,000 settled repeats, zero frame reads, writes or commits, latest selection repairs interrupted moves")
}
