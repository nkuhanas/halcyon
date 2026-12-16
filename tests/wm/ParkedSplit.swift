import DesktopCore
import OwnerDesktop
import WindowPlanner
import WindowSession

// The bottom right of this display touches the laptop. Both upper
// windows therefore park one point inside its *left* edge. An application
// can acknowledge a shrink there while refusing to disappear offscreen.
private enum ParkedFault: CaseIterable {
    case none, noResize, noPosition, afterPosition, afterResize, lateReply
}

func checkParkedSplit() throws {
    for fault in ParkedFault.allCases { try exerciseParkedSplit(fault) }
    print("PASS · send 13 to 12, verify split, ignored position and resize, late reply, supersession and reselection")
}

private func exerciseParkedSplit(_ fault: ParkedFault) throws {
    let rig = try Rig()
    let laptop = rig.screens[0]
    let upper = try Screen(id: rig.screens[1].panel.id, number: 5, builtIn: false, main: false,
                           scale: 1, bounds: Rect(-999, -1440, 2500, 1440),
                           work: Rect(-999, -1406, 2500, 1406))
    let screens = [laptop, upper]
    let saved = [Resident(rig.c, slot: 10, frame: laptop.work),
                 Resident(rig.a, slot: 12, frame: upper.work),
                 Resident(rig.b, slot: 13, frame: upper.work)]
    let initial = try OwnerDesk(session: rig.session, screens: screens, visible: [10, 13],
                                selected: 13, adopting: saved, focused: rig.b)
    let sink = Simulation()
    sink.clamp = 31
    sink.frames = [rig.c: laptop.work, rig.a: upper.work, rig.b: upper.work]
    let tx = Transactions(initial, sink)
    try tx.apply(.acquire)
    try tx.apply(.owner(OwnerIntent(.send(12), target: rig.b)))
    check(tx.desk.home(rig.b) == Slot.id(12) && tx.desk.visible == [10, 13])
    check([rig.a, rig.b].allSatisfy { Screen.parked(sink.frames[$0]!, on: screens) })
    var scenario = fault
    var current = true, staged = 0, unsafe = 0, attempts = 0
    sink.afterSend = { [unowned sink] request, checkIntent in
        check(request.window != rig.c)
        guard request.visible else { return }
        let goal = request.desired
        var frame = request.expected
        defer { sink.frames[request.window] = frame }
        var t: UInt64 = 0
        var moved = false
        try FrameSettlement.place(request, from: frame, stream: false, screens: screens, now: { t },
                                  wait: { t += UInt64($0) * 1000 }, check: checkIntent, write: { step in
            switch step {
            case .stage(let at):
                staged += 1
                moved = true
                if scenario != .noPosition { frame = frame.offset(x: at.x, y: at.y) }
                if scenario == .afterPosition { current = false }
                if scenario == .lateReply { throw PlatformReply.timedOut }
            case .position:
                frame = frame.offset(x: goal.x, y: goal.y)
            case .size:
                if moved { attempts += 1 }
                let shrunk = goal.offset(x: frame.x, y: frame.y)
                if screens.allSatisfy({ shrunk.intersection($0.bounds) == 0 }) { unsafe += 1 }
                else if !moved || scenario != .noResize { frame = shrunk }
                if moved && scenario == .afterResize { current = false }
            }
            if !Screen.parked(frame, on: screens) {
                check(frame.intersection(upper.work) == frame.width * frame.height)
                check(frame.intersection(laptop.bounds) == 0)
            }
        }, observe: { frame })
    }
    var outcome = try tx.navigate(12, current: { current })
    check(staged == 1 && unsafe == 0 && attempts <= 1)
    switch fault {
    case .none, .lateReply:
        check(attempts == 1 && tx.recovery.restored == 0)
    case .noPosition, .noResize:
        check(outcome == nil && !tx.uncertain && tx.recovery.restored == 1)
        check(tx.desk.visible == [10, 13] && tx.desk.selected == 13)
        check([rig.a, rig.b].allSatisfy { Screen.parked(sink.frames[$0]!, on: screens) })
        check(attempts == (fault == .noPosition ? 0 : 1))
    case .afterPosition, .afterResize:
        check(outcome == nil && tx.uncertain)
        check(attempts == (fault == .afterPosition ? 0 : 1))
        let newer = try tx.navigate(14, current: { true })
        check(newer != nil && tx.desk.visible == [10, 14] && !tx.uncertain)
        check([rig.a, rig.b].allSatisfy { Screen.parked(sink.frames[$0]!, on: screens) })
    }
    if outcome == nil {
        scenario = .none
        outcome = try tx.navigate(12, current: { true })
    }
    check(outcome != nil && unsafe == 0 && !tx.uncertain && tx.desk.visible == [10, 12] && tx.desk.selected == 12)
    check(sink.frames[rig.c] == laptop.work)
    check(Set([sink.frames[rig.a]!, sink.frames[rig.b]!]) ==
          [Rect(-999, -1406, 1250, 1406), Rect(251, -1406, 1250, 1406)])
    let stageCount = staged
    for _ in 0..<5 {
        _ = try tx.navigate(13, current: { true })
        _ = try tx.navigate(12, current: { true })
        check(tx.desk.selected == 12 && tx.desk.visible == [10, 12] && staged == stageCount)
    }
}
