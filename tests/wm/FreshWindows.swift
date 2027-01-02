import AppKit
import Darwin
import DesktopCore
import OwnerDesktop
import WindowPlanner
import WindowSession

private let ms: UInt64 = 1_000_000

private func incoming(_ number: UInt32, pid: pid_t = 1024, birth: UInt64 = 530) -> ManagedWindow {
    let base = Rig.make(UInt64(number))
    return ManagedWindow(id: base.id, alias: base.alias, process: UInt64(pid), birth: birth)
}

private func checkEmptySheet() throws {
    let screens = try Rig().screens
    let full = screens[0].bounds, tile = screens[0].work
    let empty = ["AXWindow", "AXUnknown", "movable", "children 0"]
    func leftover(_ frame: Rect, _ traits: [String], _ siblings: [Rect]) -> Bool {
        EmptySheet.leftover(frame, traits: traits, siblings: siblings, on: screens)
    }
    check(leftover(full, empty, [tile]))
    // In use behind a full-screen window, alone, or not the size of a display.
    check(!leftover(full, empty, [tile, full]) && !leftover(full, empty, []) && !leftover(tile, empty, [tile]))
    // Anything with content, controls, focus or no answer stays where it is.
    for traits in [["AXWindow", "AXUnknown", "movable", "children 1"], ["AXWindow", "AXUnknown", "movable", "children unreadable"],
                   ["AXWindow", "AXStandardWindow", "movable", "children 0"], ["AXWindow", "AXDialog", "movable", "children 0"],
                   ["AXWindow", "AXUnknown", "AXFocused", "movable", "children 0"], ["AXWindow", "AXUnknown", "children 0"],
                   ["AXWindow", "AXUnknown", "AXCloseButton", "movable", "children 0"]] {
        check(!leftover(full, traits, [tile]))
    }
}

private func checkWindowOwner() {
    let running = ["com.example.game", "com.example.editor"]
    func accepts(_ policy: NSApplication.ActivationPolicy, _ bundle: String?) -> Bool {
        WindowOwner.accepts(policy, bundle) { running }
    }
    check(accepts(.regular, "com.example.other") && accepts(.regular, nil))
    check(accepts(.accessory, "com.example.game.helper"))
    // Menu bar apps, agents, look-alike names and background processes.
    check(!accepts(.accessory, "com.example.menu") && !accepts(.accessory, "com.example.games.helper")
          && !accepts(.accessory, "com.example.game") && !accepts(.accessory, nil)
          && !accepts(.prohibited, "com.example.game.helper"))
}

private func checkReopenedWindow() {
    var retired = RetiredWindows()
    var rows: [UInt32: Bool] = [7: false, 8: true, 9: false]
    func cut() -> [UInt32] { retired.reopened { rows[$0] } }
    for alias in rows.keys { retired.retire(alias) }
    // Closed but kept by its app, still showing, and about to be destroyed.
    check(cut().isEmpty && cut().isEmpty)
    rows[9] = nil
    check(cut().isEmpty)
    // The same number comes back: a hidden window returns once, a destroyed one never.
    rows = [7: true, 8: true, 9: true]
    check(cut() == [7] && cut().isEmpty)
    // One that never left the screen has to leave it first.
    rows[8] = false
    check(cut().isEmpty)
    rows[8] = true
    check(cut() == [8] && cut().isEmpty)
}

private func checkArrivalEvidence() throws {
    let r = try Rig()
    var history = FreshWindows()
    var generation: UInt64 = 0
    var now = 0 as UInt64
    var probes = 0
    func cut(_ rows: [UInt32: pid_t]) {
        history.observe(rows, desk: r.desk, at: now, generation: generation) { _, _ in probes += 1; return 530 }
        now += 10 * ms
    }
    // First cut includes a dormant app. Its becoming visible is not a birth.
    cut([7: 1024, 8: 1024])
    cut([7: 1024])
    cut([7: 1024, 8: 1024])
    check(probes == 0 && history.origin(8, pid: 1024) == nil)
    let rows: [UInt32: pid_t] = [7: 1024, 8: 1024, 9: 1024]
    cut(rows)
    check(probes == 1 && history.origin(9, pid: 64) == nil)
    let fresh = history.origin(9, pid: 1024)!
    check(fresh.placement(for: incoming(9), in: r.desk, now: now)?.slot == 1)
    for stale in [incoming(8), incoming(9, pid: 1428), incoming(9, birth: 531)] {
        check(fresh.placement(for: stale, in: r.desk, now: now) == nil)
    }
    check(fresh.placement(for: incoming(9), in: r.desk, now: fresh.first - 1) == nil)
    check(fresh.placement(for: incoming(9), in: r.desk, now: fresh.first + 6_000 * ms) == nil)
    var at = fresh.first
    var retries = 0
    while let next = fresh.next(after: at) {
        check(next > at && next - fresh.first < 1_000 * ms && retries < 8)
        retries += 1
        at = next
    }
    check(retries == 7)
    generation += 1
    cut([9: 1024, 10: 1024])
    check(history.origin(9, pid: 1024) == nil && history.origin(10, pid: 1024) == nil)
    now += 2_000 * ms
    cut([11: 1024])
    check(history.origin(11, pid: 1024) == nil)
    cut([11: 1024, 12: 1024])
    check(history.origin(12, pid: 1024) != nil)
    cut([11: 1024])
    check(history.origin(12, pid: 1024) == nil)
    for _ in 0..<10_000 { cut([11: 1024]) }
    check(probes == 2)
    // The finite application probe shares one timer across overlapping launches.
    var app = ApplicationProbe()
    check(app.next(after: 0) == nil)
    app.launched(at: 0)
    check(app.next(after: 0) == 32 * ms)
    app.launched(at: ms)
    check(app.next(after: 40 * ms) == 101 * ms)
    check(app.next(after: 451 * ms) == nil && app.next(after: 500 * ms) == nil)
    let expired = DeferredWindow(pid: 8, activation: 4, focus: 2)
    check(expired.remains(owner: 8, active: 27, activation: 5, focus: { _ in fatalError() }))
    check(expired.remains(owner: 8, active: 8, activation: 4, focus: { _ in 2 }))
    check(!expired.remains(owner: 8, active: 8, activation: 4, focus: { _ in 3 }))
    check(!expired.remains(owner: 8, active: 8, activation: 5, focus: { _ in 2 }))
    check(!expired.remains(owner: nil, active: 8, activation: 4, focus: { _ in 2 }))
    let pids: Set<pid_t> = [31, 8, 27]
    check(DiscoveryOrder.processes(pids, after: 8, ticket: nil) == [27, 31, 8])
    check(DiscoveryOrder.processes(pids, after: 8, ticket: 31) == [31, 27, 8])
    check(DiscoveryOrder.processes(pids, after: 31, ticket: 31) == [8, 27, 31])
    check(DiscoveryOrder.processes([], after: 8, ticket: 31).isEmpty)
}

private func checkCoincidentArrivals() {
    let box = Rect(-800, 52, 792, 600)
    let match = NewWindowNumber(9, frame: box)!
    let pair = [box, box]
    check(WindowJoin.pair(9, rows: [9: box, 14: box], handles: pair) == nil)
    let first = match.index(pair, number: { [9, 14][$0] })
    let next = match.index(pair, number: { [14, 9][$0] })
    check(first == 0 && next == 1)
    check(match.confirms(first, next) { $0 == 0 && $1 == 1 })
    check(!match.confirms(first, next) { _, _ in false })
    check(!match.confirms(first, nil) { _, _ in true })
    for ids in [[nil, 9], [9, 0], [9, 9], [11, 14]] as [[UInt32?]] {
        check(match.index(pair, number: { ids[$0] }) == nil)
    }
    check(match.index([box.offset(x: box.x + 1, y: box.y)], number: { _ in 9 }) == nil)
    var cost = DiscoveryCosts()
    check(cost.summary == nil)
    for i in 0..<3_000 {
        cost.committed(first: 4, verified: UInt64(i + 4), background: i.isMultiple(of: 2), numbered: i == 0)
    }
    check(cost.summary?.placed == 3_000 && cost.summary?.samples == 2_048)
    check(cost.summary?.numbered == 1 && cost.summary?.background == 1_500 && cost.summary?.verifiedNS?.max == 2_047)
}

// The old admission required either focus at the second cut, an explicit
// route, or a foreground sibling covering the selected app's exact frame.
// Exercise the new rule through the actual transaction and checkpoint.
private func checkOutsideShortcut(anotherProcess: Bool, leave: Bool, sameFrame: Bool, parked: Bool) throws {
    let r = try Rig()
    let host = r.a
    let box = r.screens[0].work
    let open = sameFrame ? box : Rect(25, 58, 900, 640)
    // Some apps reopen a window where it was parked when they quit.
    let incomingBox = parked ? try r.screens[0].park(open, avoiding: r.screens) : open
    let surface = incoming(7, pid: anotherProcess ? 1125 : 1024, birth: anotherProcess ? 605 : 530)
    let pid = pid_t(surface.process)
    let state = try OwnerDesk(session: r.session, screens: r.screens, visible: [1, 11], selected: 1,
                              adopting: [Resident(host, slot: 1, frame: box)], focused: host)
    let sink = Simulation()
    sink.frames = [host: box]
    let tx = Transactions(state, sink)
    try tx.apply(.acquire)
    var history = FreshWindows()
    history.observe([1: 1024], desk: tx.desk, at: 0, generation: 0) { _, _ in nil }
    history.observe([1: 1024, 7: pid], desk: tx.desk, at: 1, generation: 0) { _, _ in surface.birth }
    let seen = history.origin(7, pid: pid)!
    if leave { _ = try tx.navigate(3, current: { true }) }
    let initialFocus = tx.desk.selection
    let current = tx.desk.selected
    let ready = 105 * ms
    func choice(_ origin: FreshWindows.Origin?, route: Int? = nil) -> ArrivalChoice? {
        ArrivalChoice(window: surface, focused: false, home: route, utility: nil, sibling: nil,
                      origin: origin, desk: tx.desk, pointer: nil, now: ready)
    }
    check(choice(nil) == nil && choice(seen, route: 6)?.slot == 6)
    let plan = choice(seen)!
    check(plan.background && plan.slot == 1 && plan.hint.anchor == host.id)
    sink.frames[surface] = incomingBox
    var holds = AdmissionHolds(guardian: 66, birth: 55)
    let result = try tx.discovered(surface, slot: plan.slot, hint: plan.hint, floating: false, holds: &holds)
    check(result.attention == nil && holds.count == 0 && !tx.uncertain)
    check(tx.desk.members == [host, surface] && tx.desk.home(surface) == Slot.id(1))
    check(tx.desk.selected == current && tx.desk.selection == initialFocus)
    let ledger = try NativeLedger(tx.desk, frames: sink.frames, login: 10)
    check(ledger.resident(surface, frame: sink.frames[surface]!, screens: r.screens)?.slot == 1)
    if !leave { _ = try tx.navigate(3, current: { true }) }
    check(sink.frames.values.allSatisfy { Screen.parked($0, on: r.screens) })
    _ = try tx.navigate(1, current: { true })
    check(sink.frames[host]!.intersection(sink.frames[surface]!) == 0)
    check(tx.desk.exposed(host) && tx.desk.exposed(surface))
    sink.frames[surface] = nil
    try tx.apply(.gone(surface))
    check(sink.frames[host] == box && tx.desk.members == [host])
}

func checkFreshWindows() throws {
    checkWindowOwner()
    checkReopenedWindow()
    try checkEmptySheet()
    try checkArrivalEvidence()
    checkCoincidentArrivals()
    for another in [true, false] {
        for leave in [true, false] {
            for sameFrame in [true, false] {
                for parked in [true, false] {
                    try checkOutsideShortcut(anotherProcess: another, leave: leave, sameFrame: sameFrame, parked: parked)
                }
            }
        }
    }
    print("PASS · sixteen outside-shortcut placements, opened in view and in the parking corner, same and different process, focus elsewhere, leave and return, close")
    print("PASS · cold and hidden baseline, inventory gaps, expiry, number ties, rotated AX work and bounded timing")
}
