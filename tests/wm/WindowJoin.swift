import DesktopCore
import OwnerDesktop
import WindowPlanner
import WindowSession

func checkWindowJoin() throws {
    let ordinary = Rect(0, 34, 1512, 949)
    let sibling = Rect(0, 33, 1512, 949)
    let pair: [UInt32: Rect] = [1: ordinary, 2: sibling]
    // Original regression: the old match count was two in both directions.
    check(pair.values.filter { $0.matches(ordinary) }.count == 2)
    for handles in [[ordinary, sibling], [sibling, ordinary]] {
        for (number, expected) in pair {
            let binding = WindowJoin.pair(number, rows: pair, handles: handles)
            check(binding?.index == handles.firstIndex(of: expected) && binding?.recheck == true)
        }
    }
    check(WindowJoin.pair(2, rows: pair, handles: [sibling]) == nil)
    check(WindowJoin.pair(1, rows: [1: ordinary], handles: [ordinary, sibling]) == nil)
    check(WindowJoin.pair(2, rows: pair, handles: [sibling, sibling]) == nil)
    check(WindowJoin.pair(2, rows: [2: ordinary], handles: [sibling])?.recheck == false)
    check(WindowJoin.pair(2, rows: [2: ordinary], handles: [ordinary.offset(x: 0, y: 29)]) == nil)
    let same: [UInt32: Rect] = [1: ordinary, 2: ordinary]
    for i in 0...1 {
        let handles = [ordinary, ordinary]
        check(WindowJoin.pair(2, rows: same, handles: handles) == nil)
        let result = WindowJoin.pair(2, rows: same, handles: handles, retained: [1: i])
        check(result?.index == 1 - i && result?.recheck == true)
        check(WindowJoin.pair(2, rows: same, handles: handles, retained: [2: i]) == nil)
        check(WindowJoin.pair(2, rows: same, handles: handles, retained: [1: 3]) == nil)
        check(WindowJoin.pair(2, rows: same, handles: handles + [ordinary], retained: [1: i]) == nil)
        check(WindowJoin.pair(2, rows: pair, handles: handles, retained: [1: i]) == nil)
    }
    try siblingArrival(navigate: false)
    try siblingArrival(navigate: true)
    print("PASS · one-point and coincident siblings, reversed AX order, stale joins, delayed focus and parking")
}

private func siblingArrival(navigate: Bool) throws {
    let model = try Rig(fold: true)
    let old = model.a, new = model.b
    let box = model.screens[0].work
    let base = try OwnerDesk(session: model.session, screens: model.screens, visible: [2], selected: 2,
                             adopting: [Resident(old, slot: 2, frame: box)], focused: old)
    let sink = Simulation()
    sink.frames = [old: box]
    let tx = Transactions(base, sink)
    try tx.apply(.acquire)
    let incoming = box.offset(x: box.x, y: box.y - 1)
    let hint = SiblingOrigin(desk: tx.desk, foreground: old.process, process: new.process, alias: new.alias,
                             frame: incoming, sibling: box)!
    check(hint.slot == 2 && hint.anchor == old)
    check(SiblingOrigin(desk: tx.desk, foreground: nil, process: new.process, alias: new.alias,
                        frame: incoming, sibling: box) == nil)
    check(SiblingOrigin(desk: tx.desk, foreground: old.process, process: old.process, alias: new.alias,
                        frame: incoming, sibling: nil) == nil)
    check(!hint.accepts(model.c, frame: incoming, on: tx.desk))
    let reused = ManagedWindow(id: new.id, alias: new.alias, process: new.process, birth: new.birth + 1)
    check(!hint.accepts(reused, frame: incoming, on: tx.desk))
    if navigate { try tx.apply(.owner(OwnerIntent(.workspace(4)))) }
    check(hint.accepts(new, frame: incoming, on: tx.desk))
    sink.frames[new] = incoming
    let result = try tx.placeArrival(new, slot: hint.slot, hint: Placement(anchor: hint.anchor.id))
    check(result.attention == nil && tx.desk.members == [old, new])
    check(tx.desk.home(new) == Slot.id(2) && tx.desk.selected == (navigate ? 4 : 2))
    if !navigate { try tx.apply(.owner(OwnerIntent(.workspace(4)))) }
    check(sink.frames.values.allSatisfy { Screen.parked($0, on: model.screens) })
    try tx.apply(.owner(OwnerIntent(.workspace(2))))
    check(tx.desk.exposed(old) && tx.desk.exposed(new))
    check(sink.frames[old]!.intersection(sink.frames[new]!) == 0)
    sink.frames[new] = nil
    try tx.apply(.gone(new))
    check(sink.frames[old] == box && tx.desk.members == [old])
    try tx.apply(.owner(OwnerIntent(.send(3), target: old)))
    check(!hint.accepts(new, frame: incoming, on: tx.desk))
}
