import OwnerDesktop
import WindowPlanner
import WindowSession

private enum Crossing: CaseIterable {
    case clamped, differentInset, unchanged, autoPlaced, atStage, slowStage, slowShrink, slowFinal, lateRead
    case supersedeStage, supersedeShrink, supersedeFinal, repeatStage, repeatShrink, repeatFinal
    case refusedStage, drift, wrongSize, ignoredFinal
}

func checkConstrainedReveal() throws {
    for fault in Crossing.allCases { try exerciseCrossing(fault) }
    print("PASS · 12 to occupied 4, system inset, conditional correction, late writes, redirects and drift fenced")
}

// Move a full-height tile off the top display onto a populated workspace
// below. The app can fit the old frame under the system menu bar before
// receiving the shrink. Its origin then survives the resize.
private func exerciseCrossing(_ fault: Crossing) throws {
    let rig = try Rig()
    let laptop = rig.screens[0]
    let upper = try Screen(id: rig.screens[1].panel.id, number: 5, builtIn: false, main: false,
                           scale: 1, bounds: Rect(-999, -1440, 2500, 1440),
                           work: Rect(-999, -1406, 2500, 1406))
    let screens = [laptop, upper]
    let homes = [Resident(rig.a, slot: 1, frame: laptop.work), Resident(rig.b, slot: 12, frame: upper.work),
                 Resident(rig.c, slot: 4, frame: laptop.work)]
    let desk = try OwnerDesk(session: rig.session, screens: screens, visible: [1, 12], selected: 12,
                             adopting: homes, focused: rig.b)
    let sink = Simulation()
    sink.clamp = 31
    sink.frames = [rig.a: laptop.work, rig.b: upper.work, rig.c: laptop.work]
    let tx = Transactions(desk, sink)
    try tx.apply(.acquire)
    check(try tx.send(OwnerIntent(.send(4), target: rig.b), beforeDispatch: {}, continuing: {}) != nil)
    let from = sink.frames[rig.b]!
    check(from.right == upper.bounds.x + 1 && tx.desk.home(rig.b) == Slot.id(4))
    var steps = [FrameSettlement.Step]()
    var landing: PlacementRequest?
    var current = true, readCount = 0
    let inset = fault == .differentInset ? 8 : 2
    sink.afterSend = { [unowned sink] request, valid, progress in
        guard request.window == rig.b, request.visible else { return }
        if landing == nil { landing = request }
        let target = request.desired
        var frame = request.expected
        defer { sink.frames[rig.b] = frame }
        var t: UInt64 = 0
        try FrameSettlement.place(request, from: frame, stream: false, screens: screens, now: { t },
                                  wait: { t += UInt64($0) * 1_000 }, check: valid, write: { step in
            steps.append(step)
            switch step {
            case .stage(let requested):
                check(steps.count == 1 && requested == from.offset(x: target.x, y: target.y))
                frame = Rect(target.x, laptop.work.y - inset, frame.width, laptop.work.height + inset)
                switch fault {
                case .unchanged: frame = requested
                case .atStage: frame = target
                case .slowStage: throw PlatformReply.timedOut
                case .supersedeStage, .repeatStage: current = false
                case .refusedStage: frame = frame.offset(x: frame.x - 6, y: frame.y)
                default: break
                }
            case .size:
                check(steps.count == 2)
                frame = target.offset(x: frame.x, y: frame.y)
                switch fault {
                case .autoPlaced: frame = target
                case .slowShrink: throw PlatformReply.timedOut
                case .supersedeShrink, .repeatShrink: current = false
                case .drift: frame = frame.offset(x: frame.x, y: frame.y - 4)
                case .wrongSize: frame = Rect(frame.x, frame.y, frame.width - 9, frame.height)
                default: break
                }
            case .position:
                check(steps.count == 3 && frame == target.offset(x: target.x, y: target.y - inset))
                check(!request.verified(frame, screens: screens))
                check(!FrameSettlement.intermediate(landing!, observed: frame, screens: screens))
                if fault != .ignoredFinal { frame = frame.offset(x: target.x, y: target.y) }
                if fault == .slowFinal { throw PlatformReply.timedOut }
                if fault == .supersedeFinal || fault == .repeatFinal { current = false }
            }
        }, observe: {
            readCount += 1
            if fault == .lateRead && t < 25_000_000 { throw WMFailure.noReadback }
            return frame
        }, progress: &progress)
        check(t < 180_000_000 && (fault != .lateRead || t >= 25_000_000))
    }
    sink.onRead = { [unowned sink] confirming in
        if confirming, let landing, let actual = sink.frames[rig.b], !landing.verified(actual, screens: screens) {
            throw FrameSettlement.mismatch(landing, actual: actual, stream: false)
        }
    }
    let outcome: Outcome?
    switch fault {
    case .refusedStage, .drift, .wrongSize, .ignoredFinal:
        refuses { _ = try tx.navigate(4, current: { true }) }
        check(tx.uncertain && tx.desk.selected == 12 && tx.desk.visible == [1, 12])
        check(steps.count == (fault == .refusedStage ? 1 : fault == .ignoredFinal ? 3 : 2))
        return
    case .repeatStage, .repeatShrink, .repeatFinal:
        check(try tx.navigate(4, current: { current }) == nil && tx.uncertain)
        check(steps.count == (fault == .repeatStage ? 1 : fault == .repeatShrink ? 2 : 3))
        current = true
        outcome = try tx.navigate(4, current: { current })
    case .supersedeStage, .supersedeShrink, .supersedeFinal:
        check(try tx.navigate(4, current: { current }) == nil && tx.uncertain)
        check(steps.count == (fault == .supersedeStage ? 1 : fault == .supersedeShrink ? 2 : 3))
        sink.onRead = nil
        check(try tx.navigate(3, current: { true }) != nil)
        check(!tx.uncertain && tx.desk.visible == [3, 12] && tx.desk.home(rig.b) == Slot.id(4))
        check([rig.a, rig.b, rig.c].allSatisfy { Screen.parked(sink.frames[$0]!, on: screens) })
        return
    case .unchanged, .autoPlaced, .atStage, .clamped, .differentInset, .slowStage, .slowShrink, .slowFinal, .lateRead:
        outcome = try tx.navigate(4, current: { true })
    }
    let expected = fault == .atStage ? 1 : fault == .autoPlaced || fault == .unchanged ? 2 : 3
    check(steps.count == expected)
    let minimumReads = fault == .repeatStage || fault == .repeatShrink ? 1 : min(expected, 2)
    check(readCount >= minimumReads)
    check(outcome != nil && !tx.uncertain && tx.desk.visible == [4, 12] && tx.desk.selected == 4)
    check(tx.recovery.lastIssue == nil && sink.frames[rig.b] == landing?.desired)
    check(sink.frames[rig.b]!.y == laptop.work.y && sink.frames[rig.c]!.right == sink.frames[rig.b]!.x)
    check(Screen.parked(sink.frames[rig.a]!, on: screens))
}
