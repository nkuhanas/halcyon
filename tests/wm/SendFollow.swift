import DesktopCore
import OwnerDesktop
import WindowPlanner
import WindowSession

// Large external above the laptop. A cross-screen move while hidden
// can constrain an otherwise ordinary window to the smaller screen.
private struct SendDesk {
    let sink = Simulation()
    let tx: Transactions
    let panel, laptop: Screen
    let source, other: ManagedWindow
    let inbox = OwnerInbox()

    init() throws {
        let rig = try Rig()
        laptop = rig.screens[0]
        panel = try Screen(id: rig.screens[1].panel.id, number: 5, builtIn: false, main: false, scale: 1,
                           bounds: Rect(-999, -1440, 2500, 1440), work: Rect(-999, -1406, 2500, 1406))
        source = rig.b
        other = rig.a
        let windows = [Resident(source, slot: 12, frame: panel.work), Resident(other, slot: 1, frame: laptop.work)]
        let desk = try OwnerDesk(session: rig.session, screens: [laptop, panel], visible: [1, 12],
                                 selected: 12, adopting: windows, focused: source)
        sink.frames = [source: panel.work, other: laptop.work]
        tx = Transactions(desk, sink)
        try tx.apply(.acquire)
    }

    func offer(_ command: Command) {
        check(inbox.offer(command, at: 10, pointer: nil, focus: FocusStamp(source, activation: 3),
                          home: 12, revision: tx.desk.layout.version.revision))
    }
}

// The pointer stays on the source display, so it cannot choose a side. Each send still splits the longer one.
private func checkRepeatedSends() throws {
    let rig = try Rig(), base = try SendDesk()
    let windows = (31...34).map { rig.window($0) }
    let desk = try OwnerDesk(session: rig.session, screens: [base.laptop, base.panel], visible: [4, 12], selected: 4,
                             adopting: windows.enumerated().map { Resident($1, slot: $0 == 0 ? 12 : 4, frame: $0 == 0 ? base.panel.work : base.laptop.work) },
                             focused: windows[1])
    let sink = Simulation()
    for (n, w) in windows.enumerated() { sink.frames[w] = n == 0 ? base.panel.work : base.laptop.work }
    let tx = Transactions(desk, sink)
    try tx.apply(.acquire)
    for w in windows.dropFirst() { try tx.apply(.owner(OwnerIntent(.send(12), target: w))) }
    let area = base.panel.work
    for w in windows {
        guard let frame = sink.frames[w] else { fatalError("a sent window has no frame") }
        check(tx.desk.home(w) == Slot.id(12) && frame.width * 5 > area.width && frame.height * 5 > area.height)
    }
    // A window that arrived floating has no tile to return to, and joins the same way.
    let loose = rig.window(36)
    sink.frames[loose] = Rect(area.x + 40, area.y + 40, 600, 400)
    try tx.apply(.owner(OwnerIntent(.workspace(12))))
    try tx.apply(.arrived(loose, 12, Placement(), floating: true))
    try tx.apply(.owner(OwnerIntent(.float, target: loose)))
    for w in windows + [loose] {
        check(sink.frames[w].map { $0.width * 5 > area.width && $0.height * 5 > area.height } == true)
    }
}

func checkSendFollow() throws {
    try checkRepeatedSends()
    for phase in 0...5 {
        for last in [4, 3, 12] {
            let r = try SendDesk()
            r.offer(.send(4))
            var followed = false
            func follow() {
                if followed { return }
                followed = true
                r.offer(.workspace(4))
                if last != 4 { r.offer(.workspace(6)); r.offer(.workspace(last)) }
            }
            if phase == 0 { follow() }
            guard let move = r.inbox.take(), move.command == .send(4) else { throw WMFailure.refused }
            if phase == 1 { follow() }
            check(r.inbox.permitsEdit(move, at: 11))
            check(move.focus.permits(move.command, focused: r.source, activation: 3))
            check(!move.focus.permits(move.command, focused: r.other, activation: 3))
            check(!move.focus.permits(move.command, focused: r.source, activation: 4))
            r.sink.onRead = { confirming in
                if phase == 2 && !confirming || phase == 5 && confirming { follow() }
            }
            r.sink.beforeSend = { if phase == 3 { follow() } }
            var parks = 0
            r.sink.onSubmit = { request in
                if phase == 4 { follow() }
                check(request.window == r.source && !request.visible)
                check(request.desired.intersection(r.laptop.bounds) == 0)
                check(request.desired.intersection(r.panel.bounds) == 1)
                parks += 1
            }
            let edit = OwnerIntent(move.command, target: move.focus.selected)
            check(try r.tx.send(edit, beforeDispatch: { check(r.inbox.permitsEdit(move, at: 12)) },
                                continuing: { fatalError() }) != nil)
            check(followed && parks == 1 && !r.inbox.current(move.sequence))
            check(!r.inbox.permitsEdit(move, at: 700_000_010))
            check(r.tx.desk.home(r.source) == Slot.id(4) && r.tx.desk.selected == 12)
            // A snapshot between keys retains the *new* home even though
            // the window has not yet physically crossed to the new display.
            let checkpoint = try NativeLedger(r.tx.desk, frames: r.sink.frames, login: 10)
            let home = checkpoint.resident(r.source, frame: r.sink.frames[r.source]!, screens: r.tx.desk.screens)
            check(home?.slot == 4 && home?.frame == r.laptop.work)
            r.sink.beforeSend = nil
            r.sink.onSubmit = nil
            r.sink.onRead = nil
            let go = r.inbox.take()!
            check(go.destination == last && !r.inbox.ready)
            check(try r.tx.navigate(last, current: { r.inbox.current(go.sequence) }) != nil)
            check(r.tx.desk.selected == last && r.tx.desk.home(r.source) == Slot.id(4))
            check(!r.tx.uncertain && r.tx.desk.members == [r.source, r.other])
            if last == 4 {
                check(r.sink.frames[r.source] == r.laptop.work && r.tx.desk.selection == r.source)
                check(r.tx.desk.visible == [4, 12] && !r.tx.desk.exposed(r.other))
            } else {
                check(!r.tx.desk.exposed(r.source))
            }
        }
    }
    let r = try SendDesk()
    r.offer(.send(4))
    check(!r.inbox.offer(.close, at: 10, pointer: nil, focus: FocusStamp(r.source, activation: 3)))
    for _ in 0..<10_000 { r.offer(.workspace(4)) }
    let expired = r.inbox.take()!
    check(r.inbox.counts.coalesced == 9_999 && expired.command == .send(4))
    r.inbox.clear()
    r.offer(.workspace(4))
    check(!r.inbox.permitsEdit(expired, at: 11))
    check(r.inbox.take()?.destination == 4 && !r.inbox.ready)
    let blocked = try SendDesk()
    var valid = true
    blocked.sink.beforeSend = { valid = false }
    let writes = blocked.sink.submitted
    refuses {
        _ = try blocked.tx.send(OwnerIntent(.send(4), target: blocked.source), beforeDispatch: {
            if !valid { throw WMFailure.focusChanged }
        }, continuing: { fatalError() })
    }
    check(blocked.sink.submitted == writes && !blocked.tx.uncertain)
    try checkCrossDisplaySteps()
    try checkDelayedSend()
    print("PASS · 12 → 4, 18 send/switch races, activation and expiry fences, source parking, latest destination")
}

private func checkCrossDisplaySteps() throws {
    let r = try SendDesk()
    let screens = r.tx.desk.screens
    let parked = try r.panel.park(r.panel.work, avoiding: screens)
    let target = r.laptop.work
    let resized = target.offset(x: parked.x, y: parked.y)
    check(parked.right == r.panel.bounds.x + 1)
    check(screens.allSatisfy { resized.intersection($0.bounds) == 0 })
    let steps = FrameSettlement.steps(from: parked, to: target, stream: false, revealingOn: screens)
    guard steps == [.stage(parked.offset(x: target.x, y: target.y)), .size, .position] else {
        print("FAIL · attempted to shrink a parked tile entirely offscreen \(steps)")
        throw WMFailure.noReadback
    }
    // If the temporary large frame touches the adjacent display, the
    // position-first shortcut is not available.
    let right = try Screen(id: r.panel.panel.id, number: 5, builtIn: false, main: false, scale: 1,
                           bounds: Rect(target.right, 0, 2500, 1440), work: Rect(target.right, 34, 2500, 1406))
    let beside = [r.laptop, right]
    let corner = try right.park(right.work, avoiding: beside)
    check(FrameSettlement.steps(from: corner, to: target, stream: false, revealingOn: beside) == [.size, .position])
    check(FrameSettlement.steps(from: r.panel.work, to: target, stream: false, revealingOn: screens) == [.size, .position])
}

private func checkDelayedSend() throws {
    for fault in [nil, Simulation.Fault.drop, .drift, .reused, .lost] {
        let r = try SendDesk()
        let writes = r.sink.submitted
        r.sink.trip = writes + 1
        r.sink.fault = fault
        var delayed = true
        r.sink.onRead = { confirming in
            if confirming && delayed {
                delayed = false
                throw TrialError.parkMismatch
            }
        }
        let edit = OwnerIntent(.send(4), target: r.source)
        func execute() throws -> Outcome? {
            try r.tx.send(edit, beforeDispatch: {}, continuing: {})
        }
        if fault == .drift || fault == .reused || fault == .lost {
            refuses { _ = try execute() }
            check(r.tx.uncertain && r.tx.desk.home(r.source) == Slot.id(12))
        } else {
            let arrived = fault == nil
            check((try execute() != nil) == arrived)
            check(!r.tx.uncertain && r.tx.desk.home(r.source) == Slot.id(arrived ? 4 : 12))
            check(r.tx.recovery.lastIssue == .parkMismatch)
            check(arrived ? r.tx.recovery.settledSends == 1 : r.tx.recovery.heldSends == 1)
        }
        check(r.sink.submitted == writes + 1)
        if !r.tx.uncertain {
            check(try r.tx.navigate(4, current: { true }) != nil)
            check(r.tx.desk.selected == 4 && r.tx.desk.exposed(r.source))
        }
    }
    print("PASS · delayed confirmation and ignored send settle without replay, drift, lost lease and identity fenced")
}
