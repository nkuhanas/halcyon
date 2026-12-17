import Darwin
import DesktopCore
import OwnerDesktop
import WindowPlanner

func check(_ ok: Bool, _ file: StaticString = #fileID, _ line: UInt = #line) {
    if !ok { fatalError("Check failed at \(file) line \(line)") }
}

func refuses(_ body: () throws -> Void, _ file: StaticString = #fileID, _ line: UInt = #line) {
    do { try body() } catch { return }
    fatalError("Expected refusal at \(file) line \(line)")
}

struct Rig {
    let session = SessionID("independent")
    let screens: [Screen]
    var a: ManagedWindow { window(1) }
    var b: ManagedWindow { window(2) }
    var c: ManagedWindow { window(3) }
    var d: ManagedWindow { window(4) }
    var desk: OwnerDesk
    var frames: [ManagedWindow: Rect]
    var seq: UInt64 = 0

    init(fold: Bool = false, partial: Bool = false) throws {
        let laptop = try Screen(id: DisplayID(session: session, epoch: 1, generation: 1),
                                number: 4, builtIn: true, main: true, scale: 2,
                                bounds: Rect(0, 0, 1501, 1040), work: Rect(0, 34, 1501, 1006))
        let secondary = try Screen(id: DisplayID(session: session, epoch: 1, generation: 2),
                                   number: 5, builtIn: false, main: false, scale: 1,
                                   bounds: Rect(-1920, -100, 1920, 1080), work: Rect(-1920, -66, 1920, 1046))
        screens = fold ? [laptop] : [laptop, secondary]
        let windows = (1...4).map { Self.make($0) }
        let homes: [Resident] = [
            Resident(windows[0], slot: 1, frame: Rect(0, 34, 700, 1006)),
            Resident(windows[1], slot: 1, frame: Rect(700, 34, 801, 1006)),
            Resident(windows[2], slot: 2, frame: Rect(0, 34, 1501, 1006)),
            Resident(windows[3], slot: 11, frame: Rect(-1920, -66, 1920, 1046)),
        ]
        frames = Dictionary(uniqueKeysWithValues: homes.map { ($0.window, $0.frame) })
        desk = try OwnerDesk(session: session, screens: screens, visible: fold ? [1] : [1, 11],
                             selected: 1, adopting: homes.reversed(), focused: windows[0])
        if partial { frames[windows[0]] = nil }
    }

    static func make(_ n: UInt64) -> ManagedWindow {
        ManagedWindow(id: WindowID(session: SessionID("independent"), epoch: 1, generation: n),
                      alias: n, process: 1024, birth: 530)
    }
    func window(_ n: UInt64) -> ManagedWindow { Self.make(n) }

    mutating func read() -> FrameSample {
        seq += 1
        return FrameSample(sequence: seq, tick: seq, frames: frames)
    }

    mutating func propose(_ change: DesktopEdit) throws -> PendingLayout {
        let input = read()
        return try desk.prepare(change, given: input)
    }

    @discardableResult
    mutating func finish(_ change: DesktopEdit) throws -> PendingLayout {
        let plan = try propose(change)
        for row in plan.writes { frames[row.window] = row.desired }
        let after = read()
        try desk.commit(plan, observed: after)
        return plan
    }

    @discardableResult
    mutating func key(_ command: Command, _ target: ManagedWindow? = nil) throws -> PendingLayout {
        try finish(.owner(OwnerIntent(command, target: target)))
    }
}

func checkDesk() throws {
    for fold in [true, false] {
        var fresh = try Rig(fold: fold)
        let visible = fold ? [1] : [1, 11]
        fresh.desk = try OwnerDesk(session: fresh.session, screens: fresh.screens, visible: visible,
                                   selected: 1, adopting: [], focused: nil)
        fresh.frames = [:]
        let empty = try fresh.finish(.acquire)
        check(empty.writes.isEmpty && fresh.desk.selection == nil && fresh.desk.visible == visible)
        try fresh.key(.workspace(12))
        fresh.frames[fresh.a] = Rect(80, 118, 601, 402)
        try fresh.finish(.arrived(fresh.a, 12, Placement(), floating: false))
        check(fresh.desk.selection == fresh.a && fresh.desk.exposed(fresh.a))
        try fresh.key(.workspace(11))
        check(!fresh.desk.exposed(fresh.a) && Screen.parked(fresh.frames[fresh.a]!, on: fresh.screens))
    }
    print("PASS · independent login with no windows, single and dual display, new arrival, bank change")
    var partial = try Rig(partial: true)
    refuses { try partial.finish(.acquire) }
    var r = try Rig()
    let (a, b, c, d) = (r.a, r.b, r.c, r.d)
    let initial = try r.finish(.acquire)
    check(initial.writes.map(\.window) == [c])
    check(Screen.parked(r.frames[c]!, on: r.screens))
    check(r.frames[a]?.right == r.frames[b]?.x && r.frames[b]?.right == 1501)
    check(r.desk.exposed(d) && r.desk.visible == [1, 11])
    let stable = r.frames
    let hold = try r.propose(.owner(OwnerIntent(.solo, target: a)))
    check(hold.writes.count == 2 && hold.writes[0].window == b)
    for row in hold.writes {
        var shouldFail = stable
        for other in hold.writes where other.window != row.window { shouldFail[other.window] = other.desired }
        refuses { try r.desk.commit(hold, observed: FrameSample(sequence: 30, tick: 29, frames: shouldFail)) }
        check(r.desk.exposed(b))
    }
    var complete = stable
    for row in hold.writes { complete[row.window] = row.desired }
    refuses { try r.desk.commit(hold, observed: FrameSample(sequence: r.seq, tick: r.seq, frames: complete)) }
    let solo = try r.key(.solo, a)
    check(!r.desk.exposed(b) && r.desk.exposed(d) && r.frames[a] == r.screens[0].work)
    refuses { try r.desk.commit(solo, observed: FrameSample(sequence: 99, tick: 99, frames: complete)) }
    refuses { try r.key(.float, b) }
    try r.key(.solo, a)
    check(r.frames == stable)
    try r.key(.fullscreen, b)
    check(!r.desk.exposed(a) && r.desk.exposed(b))
    try r.key(.fullscreen, b)
    let focused = try r.key(.focus(.left), b)
    check(focused.attention == a && focused.writes.isEmpty)
    try r.key(.move(.right), a)
    check(r.frames[a] == stable[b] && r.frames[b] == stable[a])
    refuses { try r.key(.nudge(.right), a) }
    try r.key(.float, a)
    let free = Rect(49, 57, 603, 305)
    r.frames[a] = free
    let neighbors = r.frames.filter { $0.key != a }
    try r.key(.nudge(.right), a)
    check(r.frames[a] == Rect(129, 57, 603, 305))
    try r.key(.nudge(.down), a)
    check(r.frames[a] == Rect(129, 137, 603, 305))
    try r.key(.nudge(.left), a)
    try r.key(.nudge(.up), a)
    check(r.frames == neighbors.merging([a:free], uniquingKeysWith: { _, new in new }))
    try r.key(.workspace(2))
    check(!r.desk.exposed(a) && r.desk.exposed(c) && r.desk.exposed(d))
    try r.key(.workspace(1))
    check(r.frames[a] == free)
    try r.key(.float, a)
    try r.key(.send(20), b)
    check(!r.desk.exposed(b) && r.desk.home(b) == Slot.id(20))
    try r.key(.workspace(20))
    check(r.desk.exposed(b) && r.desk.exposed(a) && !r.desk.exposed(d))
    check(r.frames[b] == r.screens[1].work)
    let e = r.window(5)
    r.frames[e] = free
    try r.finish(.arrived(e, 2, Placement(), floating: false))
    check(r.desk.selected == 20 && !r.desk.exposed(e))
    r.frames[e] = nil
    try r.finish(.gone(e))
    r.frames[e] = free
    refuses { try r.finish(.arrived(e, 2, Placement(), floating: false)) }
    var one = try Rig(fold: true)
    try one.finish(.acquire)
    for n in [11, 20, 10, 1] {
        try one.key(.workspace(n))
        check(one.desk.visible == [n] && one.desk.members.count == 4)
    }
    refuses { try one.key(.workspace(0)) }
    refuses { try one.key(.workspace(21)) }
    check(Command.available.count == 56)
    let tall = try Screen(id: DisplayID(session: r.session, epoch: 1, generation: 9),
                          number: 9, builtIn: false, main: false, scale: 1,
                          bounds: Rect(-500, 1040, 3000, 2000), work: Rect(-500, 1074, 3000, 1966))
    refuses { _ = try r.screens[0].park(free, avoiding: [r.screens[0], tall]) }
    print("PASS · two banks, fold, restore, mixed scales, reversible masks, transfers, partial siblings, races")
}
