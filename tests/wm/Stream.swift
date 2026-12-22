import DesktopCore
import OwnerDesktop
import WindowPlanner
import WindowSession

private func streamFixture(on index: Int, fitted: Bool = false) throws
    -> (Transactions, Simulation, ManagedWindow, Rect) {
    let r = try Rig()
    let slot = [4, 12][index]
    let space = r.screens[index].work
    let other = r.screens[1 - index].work
    let desk = try OwnerDesk(session: r.session, screens: r.screens, visible: [4, 12],
                             selected: slot, adopting: [Resident(r.a, slot: [12, 4][index], frame: other)],
                             focused: nil)
    let stream = r.d
    let sink = Simulation()
    sink.frames = [r.a: other]
    let tx = Transactions(desk, sink)
    try tx.apply(.acquire)
    let video = fitted ? space : Rect(space.x + 90, space.y + 45, 980, 650)
    sink.frames[stream] = video
    // No AX focus on the first stable frames. A superseded read may not
    // reserve the slot. A fresh current read attaches without any effect.
    var checks = 0
    refuses { try tx.bindVideo(stream, slot: slot, matched: video) {
        checks += 1
        return checks < 3
    } }
    refuses { try tx.bindVideo(stream, slot: slot, matched: video.offset(x: video.x + 50, y: video.y), current: { true }) }
    refuses { try tx.bindVideo(stream, slot: slot + 1, matched: video, current: { true }) }
    check(tx.desk.home(stream) == nil && sink.submitted == 0)
    try tx.bindVideo(stream, slot: slot, matched: video, current: { true })
    check(sink.submitted == 0 && tx.desk.selection == stream && tx.desk.exposed(stream))
    return (tx, sink, stream, video)
}

func checkStreamFit() throws {
    let r = try Rig()
    let stream = r.d
    let video = Rect(100, 65, 980, 650)
    var gate = StreamFit()
    check(gate.next(stream, activation: 1, frame: video, now: 3) == .wait(100_000_003))
    check(gate.next(stream, activation: 1, frame: video, now: 4) == .wait(100_000_003))
    let settled = video.offset(x: 102, y: 69)
    check(gate.next(stream, activation: 1, frame: settled, now: 100_000_003) == .wait(200_000_003))
    check(gate.next(stream, activation: 2, frame: settled, now: 200_000_003) == .wait(300_000_003))
    check(gate.next(stream, activation: 2, frame: settled, now: 300_000_003) == .fit)
    check(gate.next(stream, activation: 2, frame: video, now: 500_000_003) == .held)
    gate.reset()
    check(gate.next(stream, activation: 3, frame: video, now: 500_000_003) == .wait(600_000_003))

    for panel in 0...1 {
        // First launch before Qt gives its title bar focus. The first
        // navigation must already park the new window without a mouse click.
        do {
            let (tx, sink, id, frame) = try streamFixture(on: panel)
            let slot = tx.desk.selected
            let other = sink.frames[r.a]
            check(tx.desk.home(id) == Slot.id(slot) && sink.frames[id] == frame)
            try tx.apply(.owner(OwnerIntent(.workspace(slot + 1))))
            check(Screen.parked(sink.frames[id]!, on: r.screens))
            check(tx.desk.home(id) == Slot.id(slot) && sink.frames[r.a] == other)
            try tx.apply(.owner(OwnerIntent(.workspace(slot))))
            check(sink.frames[id] == frame && sink.frames[r.a] == other)
        }
        for fitted in [true, false] {
            let (tx, sink, id, frame) = try streamFixture(on: panel, fitted: fitted)
            var holds = AdmissionHolds(guardian: 10, birth: 20)
            let other = sink.frames[r.a]
            sink.onSubmit = { check($0.window == id && $0.visible) }
            check(try tx.tileStream(id, observed: frame, holds: &holds, authorize: {}))
            check(holds.count == 0 && !tx.uncertain && tx.recovery.streamTiles == 1)
            check(tx.desk.layout.trees[tx.desk.layout.selected]?.isFloating(id.id) == false)
            check(sink.submitted == (fitted ? 0 : 1) && sink.frames[id] == r.screens[panel].work)
            check(sink.frames[r.a] == other)
            sink.onSubmit = nil
            let n = tx.desk.selected
            try tx.apply(.owner(OwnerIntent(.workspace(n + 1))))
            check(Screen.parked(sink.frames[id]!, on: r.screens))
            refuses { _ = try tx.tileStream(id, observed: frame, holds: &holds, authorize: {}) }
            try tx.apply(.owner(OwnerIntent(.workspace(n))))
            check(sink.frames[id] == r.screens[panel].work && sink.frames[r.a] == other)
        }
    }

    // Moonlight connects in one window, then hides it and plays the video in another.
    // The video takes over the workspace without waiting for local control.
    for panel in 0...1 {
        let (tx, sink, connecting, frame) = try streamFixture(on: panel)
        var holds = AdmissionHolds(guardian: 10, birth: 20)
        check(try tx.tileStream(connecting, observed: frame, holds: &holds, authorize: {}))
        let slot = tx.desk.selected, other = sink.frames[r.a], playing = r.window(99)
        sink.frames[playing] = frame
        for (visible, replaced): ([UInt32], Bool) in [([4, 99], false), ([4], false), ([], false), ([98, 99], false), ([99], true)] {
            check(StreamFit.replaced(4, by: visible) == replaced)
        }
        refuses { try tx.bindVideo(playing, slot: slot, matched: frame, current: { true }) }
        sink.frames[connecting] = nil
        var loss = Departures()
        check(try loss.inspect([connecting: .offstage], now: 0) == .wait(until: 90_000_000))
        guard case .suspend(let hidden, let closed, _) = try loss.inspect([connecting: .offstage], now: 90_000_000)
        else { fatalError("a replaced stream window kept its workspace") }
        let sent = sink.submitted
        _ = try tx.depart(closed, suspending: hidden, observeOnly: true)
        try tx.bindVideo(playing, slot: slot, matched: frame, current: { true })
        check(sink.submitted == sent)
        check(try tx.tileStream(playing, observed: frame, holds: &holds, authorize: {}))
        check(tx.desk.home(playing) == Slot.id(slot) && sink.frames[playing] == r.screens[panel].work)
        check(sink.frames[r.a] == other && holds.count == 0)
    }

    // A stream that opens on the other display, while the selected workspace
    // is occupied, takes that display's empty workspace. Its focus then selects it.
    do {
        let sink = Simulation()
        sink.frames[r.a] = r.screens[0].work
        let desk = try OwnerDesk(session: r.session, screens: r.screens, visible: [4, 12], selected: 4,
                                 adopting: [Resident(r.a, slot: 4, frame: r.screens[0].work)], focused: r.a)
        let tx = Transactions(desk, sink)
        try tx.apply(.acquire)
        let away = Rect(r.screens[1].work.x + 90, r.screens[1].work.y + 45, 980, 650)
        sink.frames[stream] = away
        refuses { try tx.bindVideo(stream, slot: 4, matched: away, current: { true }) }
        try tx.bindVideo(stream, slot: 12, matched: away, current: { true })
        check(tx.desk.home(stream) == Slot.id(12) && tx.desk.selected == 4 && tx.desk.exposed(stream))
        check(try tx.notice(stream, current: { true }))
        check(tx.desk.selected == 12 && tx.desk.selection == stream && sink.submitted == 0)
        var holds = AdmissionHolds(guardian: 10, birth: 20)
        check(try tx.tileStream(stream, observed: away, holds: &holds, authorize: {}))
        check(sink.frames[stream] == r.screens[1].work && sink.frames[r.a] == r.screens[0].work)
    }

    // Upgrade a parked stream from the previous writer's floating checkpoint.
    // The rebind itself must be passive, including when the stream is hidden.
    do {
        let sink = Simulation()
        let saved = Rect(100, 110, 1210, 785)
        sink.frames[stream] = try r.screens[0].park(saved, avoiding: r.screens)
        sink.frames[r.a] = r.screens[0].work
        let inherited = try OwnerDesk(session: r.session, screens: r.screens, visible: [2, 11], selected: 2,
            adopting: [Resident(r.a, slot: 2, frame: r.screens[0].work),
                       Resident(stream, slot: 4, frame: saved, floating: true)], focused: r.a)
        let tx = Transactions(inherited, sink)
        try tx.rejoin()
        var holds = AdmissionHolds(guardian: 10, birth: 20)
        refuses { _ = try tx.tileStream(stream, observed: saved, holds: &holds, authorize: {}) }
        check(sink.submitted == 0)
        let reveal = try tx.navigate(4, current: { true })
        check(reveal?.attention == stream && sink.frames[stream] == saved)
        check(try tx.tileStream(stream, observed: saved, holds: &holds, authorize: {}))
        check(sink.frames[stream] == r.screens[0].work && tx.desk.selected == 4)
    }

    // The fit has no authority over an unrelated display, a moving surface,
    // a shared workspace or a lost foreground.
    do {
        let (tx, sink, id, frame) = try streamFixture(on: 0)
        var holds = AdmissionHolds(guardian: 10, birth: 20)
        refuses { _ = try tx.tileStream(id, observed: frame, holds: &holds) { throw WMFailure.focusChanged } }
        refuses { _ = try tx.tileStream(id, observed: video, holds: &holds, authorize: {}) }
        sink.frames[r.a] = video
        refuses { _ = try tx.tileStream(id, observed: frame, holds: &holds, authorize: {}) }
        check(!tx.uncertain && sink.submitted == 0 && holds.count == 0)
        sink.frames[r.a] = r.screens[1].work
        sink.frames[r.window(5)] = video
        try tx.apply(.arrived(r.window(5), 4, Placement(), floating: true), observeOnly: true)
        try tx.apply(.noticed(id), observeOnly: true)
        refuses { _ = try tx.tileStream(id, observed: frame, holds: &holds, authorize: {}) }
        check(sink.submitted == 0)
    }
    for fault in [Simulation.Fault.drop, .partial, .drift, .lost, .reused, .timeout, .late] {
        let (tx, sink, id, frame) = try streamFixture(on: 0)
        var holds = AdmissionHolds(guardian: 10, birth: 20)
        sink.trip = 1
        sink.fault = fault
        if [.drop, .partial, .drift].contains(fault) {
            check(try !tx.tileStream(id, observed: frame, holds: &holds, authorize: {}))
            check(!tx.uncertain && tx.recovery.streamConstrained == 1 && tx.recovery.streamTiles == nil)
            check(tx.desk.layout.trees[tx.desk.layout.selected]?.isFloating(id.id) == true)
        } else {
            refuses { _ = try tx.tileStream(id, observed: frame, holds: &holds, authorize: {}) }
            check(tx.uncertain)
        }
        refuses { _ = try tx.tileStream(id, observed: frame, holds: &holds, authorize: {}) }
        check(holds.count == 1 && sink.submitted == 1)
    }
    do {
        let (tx, sink, id, frame) = try streamFixture(on: 1)
        var holds = AdmissionHolds(guardian: 10, birth: 20)
        sink.afterSend = { _, _, _ in throw TrialError.writeTimeout }
        check(try tx.tileStream(id, observed: frame, holds: &holds, authorize: {}))
        check(sink.submitted == 1 && !tx.uncertain && holds.count == 0)
    }
    print("PASS · Moonlight launch before focus, park and fit on both banks, other display's empty workspace, 34pt rail, single authorized target, drift and seven faults, no replay")
}
