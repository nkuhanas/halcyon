import DesktopCore
import OwnerDesktop
import WindowPlanner
import WindowSession

// A 50/50 split on a laptop. One window takes its requested tile and the
// other enforces a larger size: the existing window, or with `newcomer` the
// arriving one, which keeps its origin and runs past the panel edge unless
// `adjusted`. Values are injected, never read from a personal profile or
// taken as a per-app rule.
private func leaf(_ side: Side, minimum: Int, secondary: Bool = false,
                  adjusted: Bool = false, newcomer: Bool = false) throws {
    let model = try Rig(fold: !secondary)
    let slot = secondary ? 18 : 10
    var screens = model.screens
    if !secondary && !adjusted {
        screens[0] = try Screen(id: screens[0].panel.id, number: 4, builtIn: true, main: true, scale: 2,
                                bounds: Rect(0, 0, 1512, 982), work: Rect(0, 34, 1512, 948))
    }
    let panel = secondary ? screens[1] : screens[0]
    let box = panel.work
    let horizontal = side == .left || side == .right
    let newLow = side == .left || side == .up
    let old = model.a, incoming = model.window(20), away = model.c
    let original = try OwnerDesk(session: model.session, screens: screens,
                                 visible: secondary ? [3, slot] : [slot], selected: slot, adopting: [
                                    Resident(old, slot: slot, frame: box),
                                    Resident(away, slot: 3, frame: screens[0].work)
                                 ], focused: old)
    let sink = Simulation()
    sink.frames = [old: box, away: screens[0].work]
    let tx = Transactions(original, sink)
    try tx.apply(.acquire)
    let untouched = sink.frames[away]!
    sink.frames[incoming] = Rect(box.x + 100, box.y + 50, 400, 360)
    var issued: [PlacementRequest] = []
    sink.onSubmit = { issued.append($0) }
    var checks = 0
    sink.onRead = { [unowned sink] confirming in
        guard confirming else { return }
        checks += 1
        guard checks == 1 else { return }
        let refusing = newcomer ? incoming : old, farSide = newcomer ? !newLow : newLow
        let half = sink.frames[refusing]!
        let x = adjusted && farSide && horizontal ? box.right - minimum : half.x
        let y = adjusted && farSide && !horizontal ? box.bottom - minimum : half.y
        sink.frames[refusing] = Rect(x, y, horizontal ? minimum : box.width, horizontal ? box.height : minimum)
        throw adjusted ? TrialError.frameMismatch : TrialError.sizeMismatch
    }
    let hint = Placement(direction: side, anchor: old.id, required: true)
    _ = try tx.placeArrival(incoming, slot: slot, hint: hint)
    check(!tx.uncertain && checks == 2 && tx.desk.selected == slot)
    check(tx.desk.home(incoming) == Slot.id(slot) && tx.desk.home(old) == Slot.id(slot))
    check(tx.desk.exposed(incoming) && tx.desk.exposed(old) && sink.frames[away] == untouched)
    check(issued.allSatisfy { first in
        issued.filter { $0.window == first.window && $0.desired == first.desired }.count == 1 && first.window != away
    })
    let kept = sink.frames[old]!, added = sink.frames[incoming]!
    let room = (horizontal ? box.width : box.height) - minimum
    if room >= (horizontal ? 120 : 80) {
        check(tx.visibleSplits == 1 && tx.recovery.constrainedArrivals == 0 && tx.recovery.fittedSplits == 1)
        check(kept.intersection(added) == 0)
        check(kept.intersection(box) + added.intersection(box) == box.width * box.height)
        let enforced = newcomer ? added : kept
        check(horizontal ? enforced.width == minimum : enforced.height == minimum)
        check(horizontal ? (added.x < kept.x) == newLow : (added.y < kept.y) == newLow)
    } else {
        check(tx.visibleSplits == 0 && tx.recovery.constrainedArrivals == 1)
        check(kept == box && tx.desk.layout.trees[Slot.id(slot)]?.isFloating(incoming.id) == true)
    }
    _ = try tx.navigate(secondary ? 11 : 3, current: { true })
    check(!tx.desk.exposed(incoming) && !tx.desk.exposed(old))
    _ = try tx.navigate(slot, current: { true })
    check(sink.frames[old] == kept && sink.frames[incoming] == added && sink.frames[away] == untouched)
    sink.frames[incoming] = nil
    try tx.apply(.gone(incoming))
    check(sink.frames[old] == box && tx.desk.selected == slot && tx.desk.members == [old, away])
}

func checkSiblingFit() throws {
    for secondary in [true, false] {
        for side in Side.allCases {
            let horizontal = side == .left || side == .right
            let n = horizontal ? (secondary ? 1150 : 940) : 612
            try leaf(side, minimum: n, secondary: secondary)
            try leaf(side, minimum: n, secondary: secondary, adjusted: true)
            try leaf(side, minimum: n, secondary: secondary, newcomer: true)
            try leaf(side, minimum: n, secondary: secondary, adjusted: true, newcomer: true)
            try leaf(side, minimum: horizontal ? (secondary ? 1850 : 1440) : (secondary ? 1020 : 909),
                     secondary: secondary)
        }
    }
    try unsafeFit()
    print("PASS · 24 constrained sibling splits, 16 constrained newcomer splits, placement on 10 and 18, round-trip navigation and 7 unsafe cuts")
}

private func unsafeFit() throws {
    enum Fault: CaseIterable { case torn, lost, moved, crossAxis, changedArrival, timeout, correction }
    for fault in Fault.allCases {
        let (tx, sink, old, new) = try exercise()
        try tx.apply(.acquire)
        let stored = sink.frames[old]!
        var count = 0, checks = 0
        sink.onRead = { [unowned sink] confirming in
            count += 1
            if !confirming {
                // Still moving: no two reads in a row agree.
                if fault == .torn && count > 2 {
                    sink.frames[old] = count % 2 == 0 ? stored : Rect(stored.x, stored.y, 940, stored.height)
                }
                if fault == .lost && count > 2 { sink.frames[old] = nil }
                return
            }
            checks += 1
            let target = sink.frames[old]!
            if checks > 1 {
                if fault == .correction { throw TrialError.sizeMismatch }
                return
            }
            sink.frames[old] = Rect(target.x + (fault == .moved ? 30 : 0), target.y,
                                    940, target.height - (fault == .crossAxis ? 50 : 0))
            if fault == .changedArrival { sink.frames[new] = Rect(800, 70, 400, 300) }
            throw fault == .timeout ? TrialError.writeTimeout : TrialError.sizeMismatch
        }
        refuses { _ = try tx.placeArrival(new, slot: 1, hint: Placement(direction: .right, anchor: old.id)) }
        check(tx.uncertain && tx.commits == 1 && tx.desk.members == [old])
        check(tx.recovery.fittedSplits == nil && tx.visibleSplits == 0)
        let sent = sink.submitted
        refuses { _ = try tx.navigate(10, current: { true }) }
        check(sink.submitted == sent && checks == (fault == .correction ? 2 : 1))
    }
}
