import DesktopCore
import OwnerDesktop
import WindowPlanner
import WindowSession

// A video app fills its tile, then locks its window to 16:9 once a picture arrives.
// It can never fill that tile again, and that must not undo the owner's selection.
func checkKeptShape() throws {
    let rig = try Rig(fold: true)
    let screens = [try Screen(id: rig.screens[0].panel.id, number: 4, builtIn: true, main: true, scale: 2,
                              bounds: Rect(0, 0, 1512, 982), work: Rect(0, 34, 1512, 948))]
    let work = screens[0].work, half = Rect(0, 34, 756, 948), wide = Rect(0, 34, 1512, 850)
    let video = rig.a, other = rig.c, neighbor = rig.window(20)

    func start(_ answer: @escaping (Rect) -> Rect) throws -> (Transactions, Simulation, () -> Int) {
        let desk = try OwnerDesk(session: rig.session, screens: screens, visible: [7], selected: 7, adopting: [
            Resident(video, slot: 7, frame: work), Resident(other, slot: 4, frame: work)
        ], focused: video)
        let sink = Simulation()
        sink.frames = [video: work, other: work]
        let tx = Transactions(desk, sink)
        try tx.apply(.acquire)
        var asked: PlacementRequest?, refusals = 0
        sink.afterSend = { [unowned sink] request, _, _ in
            guard request.window == video else { return }
            asked = request
            let from = request.expected, to = request.desired
            // A move at the same size is never sent as a resize.
            if request.visible, from.width != to.width || from.height != to.height { sink.frames[video] = answer(to) }
        }
        sink.onRead = { [unowned sink] confirming in
            guard confirming, let asked, let frame = sink.frames[video], !asked.verified(frame, screens: screens)
            else { return }
            refusals += 1
            throw FrameSettlement.mismatch(asked, actual: frame, stream: false)
        }
        return (tx, sink, { refusals })
    }
    func fit(_ r: Rect) -> Rect {
        r.width * 9 <= r.height * 16 ? Rect(r.x, r.y, r.width, r.width * 9 / 16)
            : Rect(r.x, r.y, r.height * 16 / 9, r.height)
    }

    var locked = true
    let (tx, sink, refusals) = try start { locked ? fit($0) : $0 }
    sink.frames[video] = Rect(0, 83, 1512, 850)
    for _ in 1...3 {
        check(try tx.navigate(4, current: { true }) != nil && tx.desk.selected == 4)
        check(try tx.navigate(7, current: { true }) != nil && tx.desk.selected == 7)
        check(sink.frames[video] == wide && refusals() == 1 && tx.recovery.keptTiles == 1)
    }
    check(!tx.uncertain && tx.recovery.restored == 0 && tx.desk.selection == video)

    // It stays a tile, so a neighbor gets the other half instead of opening underneath it.
    sink.frames[neighbor] = Rect(300, 200, 640, 480)
    _ = try tx.placeArrival(neighbor, slot: 7, hint: Placement(direction: .right, anchor: video.id, required: true))
    check(sink.frames[neighbor] == Rect(756, 34, 756, 948) && sink.frames[video] == fit(half))
    check(tx.desk.layout.trees[Slot.id(7)]?.floating.isEmpty == true && refusals() == 2)
    _ = try tx.apply(.owner(OwnerIntent(.fullscreen, target: video)))
    check(sink.frames[video] == wide)
    _ = try tx.apply(.owner(OwnerIntent(.fullscreen, target: video)))
    check(sink.frames[video] == fit(half) && sink.frames[neighbor] == Rect(756, 34, 756, 948))
    sink.frames[neighbor] = nil
    _ = try tx.apply(.gone(neighbor))
    check(sink.frames[video] == wide && !tx.uncertain)

    // Once the app changes its own size, it is asked to fill the tile again.
    locked = false
    sink.frames[video] = Rect(100, 100, 900, 700)
    check(try tx.navigate(4, current: { true }) != nil && tx.navigate(7, current: { true }) != nil)
    check(sink.frames[video] == work && !tx.uncertain)

    // A window narrower than its half stays there too. The new window still gets the other half.
    do {
        let (tx, sink, _) = try start { $0.width == 1512 ? $0 : Rect($0.x, $0.y, 400, $0.height) }
        sink.frames[neighbor] = Rect(300, 200, 640, 480)
        _ = try tx.placeArrival(neighbor, slot: 7, hint: Placement(direction: .right, anchor: video.id, required: true))
        check(sink.frames[video] == Rect(0, 34, 400, 948) && sink.frames[neighbor] == Rect(756, 34, 756, 948))
        check(tx.recovery.keptTiles == 1 && !tx.uncertain)
    }

    // Outside its tile, or too small to use, is still a refusal.
    for wrong in [Rect(0, 34, 1512, 960), Rect(-40, 34, 1512, 850), Rect(0, 34, 100, 60)] {
        let (tx, sink, _) = try start { _ in wrong }
        check(try tx.navigate(4, current: { true }) != nil)
        sink.frames[video] = Rect(1511, 981, 1512, 850)
        let landed = try? tx.navigate(7, current: { true })
        check((landed ?? nil) == nil && tx.desk.selected == 4 && tx.recovery.keptTiles == nil)
    }
    print("PASS · a tile that locks its shape keeps its place, size and selection, and refills once unlocked")
}
