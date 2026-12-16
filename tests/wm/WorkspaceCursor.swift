import DesktopCore
import OwnerDesktop
import WindowPlanner
import WindowSession

// Exercise the same mapping and final fences as the Cocoa thread. The fake
// sink cannot reach a display, query a real pointer or generate any events.
func checkWorkspaceCursor() throws {
    var r = try Rig()
    try r.finish(.acquire)
    let laptop = r.screens[0].panel.id, external = r.screens[1].panel.id
    let quarter = PointerSample(750, 520, on: laptop, at: 100)
    let other = PointerSample(-1440, 170, on: external, at: 100)
    func sample(_ command: Command, _ pointer: PointerSample?) -> Sample {
        let inbox = OwnerInbox()
        check(inbox.offer(command, at: 100, pointer: pointer, focus: FocusStamp(r.desk.selection, activation: 0),
                          home: r.desk.selected, revision: r.desk.layout.version.revision))
        return inbox.take()!
    }

    let select = sample(.workspace(12), quarter)
    check(WorkspaceCursor(select, committed: r.desk) == nil)
    try r.key(.workspace(12))
    let move = WorkspaceCursor(select, committed: r.desk)!
    check(move.x == -1440 && move.y == 170 && r.desk.selection == nil)
    // Selecting the already current slot can still have a cursor effect.
    let again = sample(.workspace(12), quarter)
    check(WorkspaceCursor(again, committed: r.desk)?.x == move.x)
    check(WorkspaceCursor(sample(.workspace(12), other), committed: r.desk) == nil)
    for command in [Command.send(12), .solo, .workspace(1), .launch(.ghostty)] {
        check(WorkspaceCursor(sample(command, quarter), committed: r.desk) == nil)
    }
    let reused = DisplayID(session: r.session, epoch: 2, generation: 1)
    for p in [nil, PointerSample(4, 5, on: reused, at: 100),
              PointerSample(-1, 0, on: laptop, at: 100),
              PointerSample(3002, 0, on: laptop, at: 100),
              PointerSample(0, 2080, on: laptop, at: 100),
              PointerSample(Int.max, Int.min, on: laptop, at: 100)] {
        check(WorkspaceCursor(sample(.workspace(12), p), committed: r.desk) == nil)
    }

    var submissions = 0
    func run(_ current: PointerSample?, _ observed: PointerSample?, latest: UInt64 = 1,
             allowed: UInt64? = 1, local: Bool = true, buttons: Int = 0, now: UInt64 = 200,
             succeeds: Bool = true) -> WorkspaceCursor.Result {
        let before = submissions
        return move.submit(latest: latest, allowed: allowed, local: local, buttons: buttons, now: now,
                           read: { submissions == before ? current : observed }) { x, y in
            check(x == other.x && y == other.y && submissions == before)
            submissions += 1
            return succeeds
        }
    }
    check(run(nil, other) == .withheld)
    check(run(other, other) == .withheld)
    check(run(PointerSample(752, 520, on: laptop, at: 101), other) == .withheld)
    check(run(quarter, other, latest: 2) == .withheld)
    check(run(quarter, other, allowed: nil) == .withheld)
    check(run(quarter, other, allowed: 2) == .withheld)
    check(run(quarter, other, local: false) == .withheld)
    check(run(quarter, other, buttons: 4) == .withheld)
    check(run(quarter, other, now: 99) == .withheld)
    check(run(quarter, other, now: 700_000_100) == .withheld)
    check(submissions == 0)
    check(run(quarter, other, now: 700_000_099) == .matched)
    check(run(quarter, nil) == .unconfirmed)
    check(run(quarter, quarter) == .unconfirmed)
    check(run(quarter, other, succeeds: false) == .unconfirmed && submissions == 4)

    let back = sample(.workspace(1), other)
    try r.key(.workspace(1))
    let reverse = WorkspaceCursor(back, committed: r.desk)!
    check(reverse.x == 375 && reverse.y == 260)
    var at = other
    let verified = reverse.submit(latest: 1, allowed: 1, local: true, buttons: 0, now: 101, read: { at }) { x, y in
        at = PointerSample(2 * x, 2 * y, on: laptop, at: 101)
        return true
    }
    check(verified == .matched)
    // Independent normalized coordinate check across both directions. Include
    // corners, the menu strip, negative origins, fractional ratios and edges.
    var points = 0
    for (source, target, slot) in [(1, 0, 1), (0, 1, 11)] {
        try r.key(.workspace(slot))
        let a = r.screens[source], b = r.screens[target].bounds
        let width = a.bounds.width * a.panel.scale, height = a.bounds.height * a.panel.scale
        for dx in [0, 1, width / 3, width / 2, width - 2, width - 1] {
            for dy in [0, 1, height / 4, height / 2, height - 2, height - 1] {
                let point = PointerSample(a.bounds.x * a.panel.scale + dx, a.bounds.y * a.panel.scale + dy,
                                          on: a.panel.id, at: 100)
                let result = WorkspaceCursor(sample(.workspace(slot), point), committed: r.desk)!
                let x = Double(dx) / Double(width) * Double(b.width)
                let y = Double(dy) / Double(height) * Double(b.height)
                check(result.x == b.x + min(b.width - 1, Int(x.rounded())))
                check(result.y == b.y + min(b.height - 1, Int(y.rounded())))
                points += 1
            }
        }
    }
    var folded = try Rig(fold: true)
    try folded.finish(.acquire)
    try folded.key(.workspace(12))
    check(WorkspaceCursor(select, committed: folded.desk) == nil)
    // Destination comes from the committed assignment, not the slot number.
    let mixed = try OwnerDesk(session: r.session, screens: r.screens, visible: [12, 2], selected: 2,
                              adopting: [], focused: nil, banks: [[12, 13], [1, 2]])
    check(WorkspaceCursor(sample(.workspace(2), quarter), committed: mixed)?.x == -1440)
    print("PASS · \(points) relative positions, mixed scales, empty and folded slots, custom banks, movement, revocation and readback")
}
