import DesktopCore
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
        _ = try tx.placeArrival(window, slot: 12, hint: Placement(direction: .right))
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
