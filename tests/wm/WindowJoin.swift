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
    try checkReattachment()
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

private func checkReattachment() throws {
    var r = try Rig()
    try r.finish(.acquire)
    try r.key(.workspace(3))
    let parked = r.frames[r.a]!
    let rows: [UInt32: Rect] = [1: parked, 2: parked]
    let handles = [parked, parked]
    check(Screen.parked(parked, on: r.screens))
    check(WindowJoin.pair(1, rows: rows, handles: handles) == nil)
    check(Reattachment([1], at: parked) == nil && Reattachment([0, 1], at: parked) == nil)
    let group = Reattachment([1, 2], at: parked)!
    var reads = 0
    func lookup(_ i: Int) -> UInt32? { reads += 1; return UInt32(i + 1) }
    let other = parked.offset(x: parked.x, y: parked.y - 1)
    for sample in [[1: parked], [1: parked, 3: parked], [1: parked, 2: other], [1: parked, 2: parked, 3: parked]] as [[UInt32: Rect]] {
        check(group.match(rows: sample, handles: handles, number: lookup) == nil)
    }
    for cut in [[parked], [other, parked], [other, other], handles + [parked], handles + [other]] {
        check(group.match(rows: rows, handles: cut, number: lookup) == nil)
    }
    check(reads == 0)
    let first = group.match(rows: rows, handles: handles, number: lookup)!
    let second = group.match(rows: rows, handles: handles, number: { UInt32(2 - $0) })!
    check(first == [1: 0, 2: 1] && reads == 2)
    check(group.stable(first, second, same: { $0 == 1 - $1 }))
    check(!group.stable(first, second, same: { $0 == $1 }))
    check(!group.stable(first, [1: 0], same: { _, _ in true }))
    for cut in [[nil, nil], [nil, 2], [0, 2], [1, 1], [1, 3]] as [[UInt32?]] {
        check(group.match(rows: rows, handles: handles, number: { cut[$0] }) == nil)
    }

    // A confirmed reattachment must not expose either parked sibling.
    // Only a subsequent owner navigation can place them.
    r.frames[r.b] = parked
    let cache = try NativeLedger(r.desk, frames: r.frames, login: 9)
    let residents = r.frames.compactMap { cache.resident($0.key, frame: $0.value, screens: r.screens) }
    let desk = try OwnerDesk(session: r.session, screens: r.screens, visible: r.desk.visible,
                             selected: r.desk.selected, adopting: residents, focused: nil)
    let sink = Simulation()
    sink.frames = r.frames
    let tx = Transactions(desk, sink)
    try tx.rejoin(following: cache)
    check(sink.submitted == 0 && tx.desk.selected == 3 && tx.desk.members == r.desk.members)
    check(tx.desk.home(r.a) == Slot.id(1) && tx.desk.home(r.b) == Slot.id(1))
    check(try tx.navigate(1, current: { true }) != nil)
    let a = sink.frames[r.a]!, b = sink.frames[r.b]!
    check(tx.desk.exposed(r.a) && tx.desk.exposed(r.b) && a.intersection(b) == 0)
    check(a.width + b.width == r.screens[0].work.width && a.height == b.height)
    print("PASS · ambiguous restart only, exact cohort twice, reordered handles, failed private lookup, parked pair revealed by owner")
}
