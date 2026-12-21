import DesktopCore
import Foundation
import OwnerDesktop
import WindowPlanner
import WindowSession

// A utility on a large display above a smaller Retina panel. The app
// accepts a smaller window but caps an attempt to fill the larger one.
private struct UtilityDesk {
    let screens: [Screen]
    let window: ManagedWindow
    let sink = Simulation()
    let tx: Transactions
    let free = Rect(160, -1406, 1280, 1024)

    init() throws {
        let model = try Rig()
        window = model.window(9)
        let upper = try Screen(id: model.screens[1].panel.id, number: 9, builtIn: false, main: false,
                               scale: 1, bounds: Rect(-999, -1440, 2500, 1440),
                               work: Rect(-999, -1406, 2500, 1406))
        screens = [model.screens[0], upper]
        let initial = try OwnerDesk(session: model.session, screens: screens, visible: [1, 12],
                                    selected: 12, adopting: [], focused: nil)
        tx = Transactions(initial, sink)
        try tx.rejoin()
        sink.frames[window] = free
    }
}

func checkUtilityPanel() throws {
    let u = try UtilityDesk()
    let tx = u.tx, sink = u.sink, window = u.window
    let home = Slot.id(3), laptop = u.screens[0], screens = u.screens
    let fitted = Rect(laptop.work.right - u.free.width, laptop.work.y, u.free.width, laptop.work.height)
    _ = try tx.apply(.arrived(window, 12, Placement(), floating: true), observeOnly: true)
    check(sink.submitted == 0)
    // The app pins a taller toolbar than the old 64-point limit.
    sink.clamp = 65
    try tx.apply(.owner(OwnerIntent(.send(3), target: window)))
    check(tx.desk.home(window) == home && !tx.desk.exposed(window))
    check(Screen.parked(sink.frames[window]!, on: screens))
    check(tx.desk.floatFrames[window] == fitted)
    check(sink.frames[window]!.intersection(screens[1].bounds) == 66)
    check(sink.frames[window]!.intersection(laptop.bounds) == 0)
    for _ in 0..<5 {
        _ = try tx.navigate(3, current: { true })
        check(sink.frames[window] == fitted && tx.desk.exposed(window))
        let count = sink.submitted
        check(try tx.notice(window, current: { true }))
        check(tx.desk.selected == 3 && tx.desk.visible == [3, 12] && sink.submitted == count)
        _ = try tx.navigate(12, current: { true })
        check(tx.desk.exposed(window) && sink.submitted == count && tx.desk.home(window) == home)
        _ = try tx.navigate(1, current: { true })
        check(tx.desk.visible == [1, 12] && !tx.desk.exposed(window) && !tx.uncertain)
        check(sink.submitted == count + 1 && Screen.parked(sink.frames[window]!, on: screens))
    }
    let corner = sink.frames[window]!
    let ledger = try NativeLedger(tx.desk, frames: sink.frames, login: 42)
    let saved = ledger.resident(window, frame: corner, screens: screens)
    check(saved?.slot == 3 && saved?.floating == true && saved?.frame == fitted)
    let park = try laptop.park(fitted, avoiding: screens)
    for height in [1, 48, 64, 65, 66, 72, 73, 90] {
        let pinned = park.offset(x: park.x, y: laptop.bounds.bottom - height)
        check(Screen.confirmsPark(pinned, target: park, on: screens) == (height <= 72))
        check(!Screen.confirmsPark(pinned.offset(x: park.x - 1, y: pinned.y), target: park, on: screens))
        check(!Screen.confirmsPark(pinned.offset(x: park.x + 1, y: pinned.y), target: park, on: screens))
    }
    // A one-column strip touching the display immediately below is not
    // parking. Nor can the other display confirm this desk's corner.
    let overBoth = park.offset(x: park.x, y: -66)
    check(!Screen.parked(overBoth, on: screens))
    check(!Screen.confirmsPark(overBoth, target: park, on: screens))
    check(!Screen.confirmsPark(corner, target: try screens[1].park(fitted, avoiding: screens), on: screens))
    print("PASS · tall toolbar, send to 3, five click and park cycles, stable home, other bank unchanged")

    let other = try UtilityDesk()
    try other.tx.apply(.arrived(window, 3, Placement(), floating: true))
    _ = try other.tx.navigate(3, current: { true })
    check(other.sink.frames[window] == fitted && other.tx.desk.home(window) == home)
    let visible = try UtilityDesk()
    try visible.tx.apply(.arrived(window, 1, Placement(), floating: true))
    check(visible.sink.frames[window] == fitted)
    // A writer can join between the old session's park and its failed
    // readback. Do not replace a valid saved float with the corner strip.
    let recovered = Transactions(try OwnerDesk(session: window.id.session, screens: screens, visible: [3, 12],
                                              selected: 3, adopting: [saved!], focused: nil), sink)
    let count = sink.submitted
    try recovered.rejoin()
    check(sink.submitted == count)
    _ = try recovered.navigate(3, current: { true })
    check(sink.submitted == count + 1 && sink.frames[window] == fitted && recovered.desk.exposed(window))
    print("PASS · profiled floats translate across scales, late rejoin never saves the corner as a visible frame")
    // An older checkpoint may contain the intermediate one-column
    // position as the preferred visible frame, even high on a screen.
    for strip in [corner, corner.offset(x: corner.x, y: laptop.work.y - 2)] {
        let resident = Resident(window, slot: 3, frame: strip, floating: true)
        let old = try OwnerDesk(session: window.id.session, screens: screens, visible: [1, 12],
                                selected: 12, adopting: [resident], focused: nil)
        let port = Simulation()
        port.frames[window] = corner
        let fresh = Transactions(old, port)
        try fresh.rejoin()
        check(port.submitted == 0 && fresh.desk.floatFrames[window] == fitted)
        _ = try fresh.navigate(3, current: { true })
        check(port.frames[window] == fitted && port.submitted == 1)
    }
    print("PASS · one-column interrupted park never becomes a visible float or moves before a new selection")
    try checkSizeLimit()
    try checkAdmissionHolds()
    try checkSecondTry()
}

// A stable maximum size can be smaller than the requested work area.
// Same origin and independent matching reads are required. A moved
// window, partial view or unrelated change never confirms this case.
private func checkSizeLimit() throws {
    for split in [false, true] {
        let u = try UtilityDesk()
        let tx = u.tx, sink = u.sink, window = u.window
        let other = Rig.make(8)
        let panel = u.screens[1].work
        if split {
            sink.frames[other] = panel
            _ = try tx.placeArrival(other, slot: 12, hint: Placement())
        }
        var submissions = 0, readbacks = 0
        sink.onSubmit = { request in
            if request.window == window { submissions += 1 }
        }
        sink.onRead = { [unowned sink] checking in
            guard checking else { return }
            readbacks += 1
            if readbacks == 1 {
                let request = sink.frames[window]!
                sink.frames[window] = Rect(request.x, request.y, min(1280, request.width), 1024)
                throw TrialError.sizeMismatch
            }
        }
        var holds = AdmissionHolds(guardian: 42, birth: 7)
        _ = try tx.discovered(window, slot: 12, hint: Placement(direction: .right), floating: false,
                              holds: &holds)
        check(holds.count == 0)
        check(tx.desk.exposed(window) && tx.desk.floatFrames[window] == sink.frames[window])
        check(!tx.uncertain && tx.recovery.constrainedArrivals == 1 && tx.visibleSplits == 0)
        check(submissions == 1 && readbacks == 2)
        if split { check(sink.frames[other] == panel) }
        let final = sink.frames[window]
        _ = try tx.navigate(14, current: { true })
        _ = try tx.navigate(12, current: { true })
        check(sink.frames[window] == final && tx.desk.home(window) == Slot.id(12))
    }
    print("PASS · maximum-size arrival on empty and occupied slots, one resize, verified return, no repeat")
}

private func checkAdmissionHolds() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
                                           attributes: [.posixPermissions: 0o700])
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appendingPathComponent("checkpoint")
    for floating in [false, true] {
        let u = try UtilityDesk()
        let window = u.window, sink = u.sink, tx = u.tx
        var holds = AdmissionHolds(guardian: 44, birth: 171)
        let committed = try NativeLedger(tx.desk, frames: [:], login: 42)
        try committed.save(file)
        // A new worker will not have this AX handle or any confirmed
        // placement for it. Neither a moved window nor an unsafe park
        // qualifies for automatic correction.
        sink.onRead = { [unowned sink] checking in
            if checking {
                sink.frames[window] = Rect(-500, -1200, 640, 400)
                throw floating ? TrialError.parkMismatch : TrialError.frameMismatch
            }
        }
        refuses {
            _ = try tx.discovered(window, slot: floating ? 3 : 12, hint: Placement(), floating: floating,
                                  holds: &holds)
        }
        check(tx.uncertain && tx.desk.members.isEmpty && sink.submitted == 1 && holds.count == 1)
        check(holds.traces.map(\.pid) == [pid_t(window.process)])
        // A failed tile says what it asked for and where the window went instead.
        let moved = Rect(-500, -1200, 640, 400), dispute = holds.traces[0].dispute
        check(floating ? dispute == nil : dispute?.before == u.free && dispute?.asked == u.screens[1].work && dispute?.seen == [moved, moved])
        refuses { try NativeLedger.preserve(holds, at: file, login: 43) }
        try NativeLedger.preserve(holds, at: file, login: 42)
        guard let ledger = NativeLedger.read(file, login: 42) else { throw TrialError.inventory }
        check(ledger.count == 0 && ledger.admissions(guardian: 44, birth: 171) == holds)
        let exe = Bundle.main.executableURL!.resolvingSymlinksInPath().path
        let child = try TrialChild(exe, ["--check-held", file.path])
        defer { child.stop() }
        let deadline = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) + 5_000_000_000
        let raw = try child.line(until: deadline)
        let report = try JSONDecoder().decode(Progress.self, from: raw)
        guard case .sample(let summary) = report else { throw TrialError.unverified }
        check(summary.heldArrivals == 1 && summary.writes == 0 && summary.frames == 1)
        let text = String(decoding: raw, as: UTF8.self)
        for field in ["pid", "number", "alias", "guardian", "keys", "birth"] { check(!text.contains(field)) }
        check(child.stop(graceMS: 800) == 0)
        check(ledger.admissions(guardian: 45, birth: 171).count == 0)
        check(ledger.admissions(guardian: 44, birth: 172).count == 0)
        let banks = [Array(1...10), Array(11...20)]
        let page = try ledger.page(screens: u.screens, banks: banks)
        let fresh = try OwnerDesk(session: window.id.session, screens: u.screens, visible: page.visible,
                                  selected: page.selected, adopting: [], focused: nil, banks: banks,
                                  rememberedSlots: page.remembered)
        let replacement = Transactions(fresh, sink)
        sink.onRead = nil
        try replacement.rejoin()
        var restored = ledger.admissions(guardian: 44, birth: 171)
        let same = ManagedWindow(id: Rig.make(30).id, alias: window.alias, process: window.process, birth: window.birth)
        for _ in 0..<100 {
            restored.reconcile(now: 1) { _ in (1024, u.free) }
            refuses {
                _ = try replacement.discovered(same, slot: 1, hint: Placement(), floating: !floating,
                                               holds: &restored)
            }
        }
        check(sink.submitted == 1 && !replacement.uncertain && restored.count == 1)
        let other = Rig.make(25)
        sink.frames[other] = u.free
        _ = try replacement.discovered(other, slot: 12, hint: Placement(), floating: true, holds: &restored)
        _ = try replacement.navigate(14, current: { true })
        check(sink.submitted == 2 && replacement.desk.selected == 14 && restored.count == 1)
        var restarted = restored
        let new = ManagedWindow(id: same.id, alias: same.alias, process: same.process, birth: same.birth + 1)
        check(restarted.admits(new) && restarted.count == 0)
        restored.reconcile(now: 1) { _ in nil }
        check(restored.count == 1 && !restored.admits(same))
        restored.reconcile(now: 1) { _ in (1024, u.free) }
        restored.reconcile(now: 1) { _ in nil }
        check(restored.count == 1)
        restored.reconcile(now: 1) { _ in nil }
        check(restored.count == 0 && restored.admits(same))
    }

    // No eviction of a still-live negative entry to make room for a
    // different app. Saturation must reject *before* the next dispatch.
    var full = AdmissionHolds(guardian: 44, birth: 171)
    for n in 1...OwnerDesk.limit + 1 {
        let u = try UtilityDesk()
        let window = Rig.make(UInt64(n + 200))
        u.sink.frames[window] = u.free
        u.sink.onRead = { if $0 { throw TrialError.unverified } }
        refuses { _ = try u.tx.discovered(window, slot: 3, hint: Placement(), floating: true, holds: &full) }
        check(u.sink.submitted == (n <= OwnerDesk.limit ? 1 : 0))
    }
    check(full.count == OwnerDesk.limit && !full.admits(Rig.make(201)))
    full.reconcile(now: 1) { ($0 == 201 ? 2048 : 1024, Rect(0, 0, 640, 400)) }
    check(full.count == OwnerDesk.limit - 1 && full.admits(Rig.make(400)))
    print("PASS · automatic placement held over worker return, 200 blocked repeats, unrelated edits and reuse")
}

// An app can restore its own window just after it opens, over the first
// placement, then accept the same tile. Only one more try, only once still.
private func checkSecondTry() throws {
    for refused in [false, true] {
        let u = try UtilityDesk()
        let window = u.window, sink = u.sink, tile = u.screens[1].work, restored = Rect(400, 60, 800, 900)
        var holds = AdmissionHolds(guardian: 44, birth: 171)
        sink.onRead = { [unowned sink] checking in
            if checking {
                sink.frames[window] = restored
                throw TrialError.frameMismatch
            }
        }
        refuses { _ = try u.tx.discovered(window, slot: 12, hint: Placement(), floating: false, holds: &holds) }
        let second: UInt64 = 1_000_000_000, start = second, alias = UInt32(window.alias)
        func see(_ frame: Rect, at seconds: Double) {
            holds.reconcile(now: start + UInt64(seconds * Double(second))) { _ in (pid_t(window.process), frame) }
        }
        see(u.free, at: 0)
        see(u.free, at: 1.9)
        see(restored, at: 2)
        check(holds.resting(alias) && !holds.admits(window) && holds.next == start + 4 * second)
        see(restored, at: 3.9)
        check(holds.resting(alias) && holds.traces[0].retry)
        see(restored, at: 4)
        check(!holds.resting(alias) && holds.next == nil && holds.admits(window))
        // The worker that failed is gone. Its replacement makes the second try.
        let tx = Transactions(try OwnerDesk(session: window.id.session, screens: u.screens, visible: [1, 12],
                                            selected: 12, adopting: [], focused: nil), sink)
        try tx.rejoin()
        if !refused { sink.onRead = nil }
        let before = sink.submitted
        if refused {
            refuses { _ = try tx.discovered(window, slot: 12, hint: Placement(), floating: false, holds: &holds) }
            for n in 5...60 { see(restored, at: Double(n)) }
            check(holds.count == 1 && !holds.admits(window) && !holds.traces[0].retry && holds.next == nil)
        } else {
            _ = try tx.discovered(window, slot: 12, hint: Placement(), floating: false, holds: &holds)
            check(holds.count == 0 && sink.frames[window] == tile && tx.desk.home(window) == Slot.id(12))
        }
        check(sink.submitted == before + 1)
    }
    print("PASS · an app that moved its own window while opening gets one more try once still, then none")
}

// A fresh process gets only a negative marker from a private test file.
// A different generation counter in the new process cannot bypass it.
func checkHeldInChild(_ file: URL) throws {
    guard let ledger = NativeLedger.read(file, login: 42) else { throw TrialError.inventory }
    var holds = ledger.admissions(guardian: 44, birth: 171)
    let independent = try UtilityDesk()
    let id = independent.window
    refuses {
        _ = try independent.tx.discovered(id, slot: 12, hint: Placement(), floating: false, holds: &holds)
    }
    check(independent.tx.desk.members.isEmpty && !independent.tx.uncertain)
    try Wire.report(.sample(WriterReceipt(writes: independent.sink.submitted, frames: independent.tx.commits,
                                          heldArrivals: holds.count)))
}
