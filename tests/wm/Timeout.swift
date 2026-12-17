import OwnerDesktop
import WindowPlanner
import WindowSession

func checkTimeoutRecovery() throws {
    var rig = try Rig()
    try rig.finish(.acquire)
    func start() -> (Simulation, Transactions) {
        let sink = Simulation()
        sink.sequence = rig.seq + 1
        sink.frames = rig.frames
        return (sink, Transactions(rig.desk, sink))
    }

    for at in 1...3 {
        for delivered in [false, true] {
            let (sink, tx) = start()
            var submitted = [PlacementRequest]()
            sink.afterSend = { [unowned sink] request, _, _ in
                submitted.append(request)
                if submitted.count == at {
                    if !delivered { sink.frames[request.window] = request.expected }
                    throw TrialError.writeTimeout
                }
            }
            let outcome = try tx.navigate(2, current: { true })
            check(!tx.uncertain && tx.desk.selected == (delivered ? 2 : 1))
            check(tx.recovery.lastIssue == .writeTimeout && (outcome != nil) == delivered)
            check(tx.recovery.restored == (delivered ? 0 : 1) && tx.recovery.resumed == (delivered ? 1 : 0))
            check(submitted.count == (delivered ? 3 : 2 * at - 1))
            check(submitted.allSatisfy { candidate in
                submitted.filter { $0.window == candidate.window && $0.desired == candidate.desired }.count == 1
            })
            if !delivered { check(sink.frames == rig.frames) }
            sink.afterSend = nil
            let next = try tx.navigate(10, current: { true })
            check(next != nil && tx.desk.selected == 10 && !tx.uncertain)
        }
    }

    // A late application can still complete a timed-out message. The new
    // key interrupts its readback loop, including between whole-window calls.
    for delivered in [false, true] {
        let (sink, tx) = start()
        var current = true
        var pauses = 0
        sink.afterSend = { [unowned sink] request, checking, _ in
            if !delivered { sink.frames[request.window] = request.expected }
            _ = try FrameSettlement.submit(request, step: .position, screens: rig.screens,
                                           now: { 0 }, wait: { _ in pauses += 1 }, check: checking,
                                           once: { throw PlatformReply.timedOut }, observe: {
                current = false
                throw WMFailure.noReadback
            })
        }
        let result = try tx.navigate(10, current: { current })
        check(result == nil && tx.uncertain && pauses == 0 && sink.submitted == 1)
        sink.afterSend = nil
        let next = try tx.navigate(1, current: { true })
        check(next != nil && !tx.uncertain && sink.frames == rig.frames && tx.desk.selected == 1)
        check(sink.submitted == (delivered ? 2 : 1))
    }

    // No restoration over a lost identity, stale/torn read, unrelated edit,
    // withdrawn authority, or a second ambiguous write.
    for fault in 0...5 {
        let (sink, tx) = start()
        var reads = 0
        sink.onRead = { [unowned sink] _ in
            reads += 1
            if fault == 0 && reads == 3 { sink.frames[rig.d] = nil }
            if fault == 1 && reads == 3 { sink.frames[rig.a] = rig.frames[rig.a] }
            if fault == 2 && reads == 2 { sink.frames[rig.d] = Rect(50, 80, 300, 400) }
            if fault == 3 && reads == 2 { sink.sequence -= 1 }
        }
        sink.afterSend = { [unowned sink] _, _, _ in
            if fault == 4 { sink.blocked = true }
            if fault != 5 || sink.submitted <= 2 { throw TrialError.writeTimeout }
        }
        refuses { _ = try tx.navigate(2, current: { true }) }
        let sent = sink.submitted
        check(tx.uncertain && tx.commits == 0)
        refuses { _ = try tx.navigate(1, current: { true }) }
        check(sent == sink.submitted)
    }
    print("PASS · late, ignored and superseded AX writes, scoped return, fresh navigation and six unrecoverable faults")
}
func checkConstrainedArrival() throws {
    enum Scenario: CaseIterable {
        case settled, constrained, adjustedOrigin, unrelated, wrongPanel, smaller, missing, noAck, secondFailure
    }
    for test in Scenario.allCases {
        let (tx, sink, first, new) = try exercise()
        try tx.apply(.acquire)
        let old = sink.frames[first]!
        let hint = Placement(direction: .right, anchor: first.id, required: true)
        let constrained = Rect(430, 60, 960, 620)
        var checked = 0, submissions = 0
        sink.onSubmit = { request in
            if request.window == new { submissions += 1 }
        }
        sink.onRead = { [unowned sink] confirming in
            guard confirming else { return }
            checked += 1
            guard checked == 1 else {
                if test == .secondFailure { throw TrialError.sizeMismatch }
                return
            }
            switch test {
            case .settled: break
            case .missing: sink.frames[new] = nil
            case .wrongPanel: sink.frames[new] = Rect(-1560, 40, 960, 620)
            case .smaller: sink.frames[new] = Rect(130, 110, 200, 200)
            case .unrelated:
                sink.frames[first] = Rect(40, 90, 500, 380)
                sink.frames[new] = constrained
            default: sink.frames[new] = constrained
            }
            if test == .noAck { throw TrialError.writeTimeout }
            throw test == .adjustedOrigin ? TrialError.frameMismatch : TrialError.sizeMismatch
        }
        func join() throws { _ = try tx.placeArrival(new, slot: 1, hint: hint) }
        switch test {
        case .settled:
            try join()
            check(tx.visibleSplits == 1 && tx.recovery.resumed == 1 && tx.recovery.constrainedArrivals == 0)
            check(tx.desk.exposed(new) && checked == 2 && !tx.uncertain)
        case .constrained, .adjustedOrigin:
            try join()
            check(tx.desk.exposed(new) && tx.desk.layout.trees[Slot.id(1)]?.isFloating(new.id) == true)
            check(checked == 2 && !tx.uncertain && sink.frames[first] == old && sink.frames[new] == constrained)
            check(tx.visibleSplits == 0 && tx.recovery.constrainedArrivals == 1)
            check(submissions == 1)
            _ = try tx.navigate(10, current: { true })
            _ = try tx.navigate(1, current: { true })
            check(sink.frames[first] == old && sink.frames[new] == constrained)
            continue
        default:
            refuses { try join() }
            check(tx.uncertain && tx.commits == 1 && tx.recovery.constrainedArrivals == 0)
            check(tx.desk.members == [first] && tx.visibleSplits == 0)
        }
        check(submissions == 1)
    }
    print("PASS · verified late split, constrained launch as float, original sibling restored and six unsafe returns refused")
}
