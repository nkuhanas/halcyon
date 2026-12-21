import DesktopCore
import DesktopProfile
import Foundation
import OwnerDesktop
import SQLite3
import WindowPlanner
import WindowSession

func checkLaunch() throws {
    for fold in [false, true] {
        let rig = try Rig(fold: fold)
        for screen in rig.screens {
            let top = rig.screens[0].bounds.height
            let frame = LandingState.receiverFrame(screen.bounds, primaryHeight: top)
            check(frame.size == CGSize(width: 1, height: 1))
            check(frame.minX == CGFloat(screen.bounds.x + 2))
            check(frame.minY > CGFloat(top - screen.work.y) && frame.maxY < CGFloat(top - screen.bounds.y))
        }
    }
    check(Command.named("app.ghostty", slots: []) == .launch(.ghostty))
    check(Command.named("app.yazi", slots: []) == .launch(.yazi))
    check(Command.named("app.halcyon", slots: []) == .launch(.halcyon))
    for app in Destination.allCases {
        // Construct the actual AppKit configuration, never open a URL.
        let config = LaunchSpec.configuration(for: .route(app), arguments: ["--fixture"])
        check(config.arguments == ["--fixture"] && !config.promptsUserIfNeeded)
        if [.ghostty, .yazi, .halcyon].contains(app) { check(config.activates && config.createsNewApplicationInstance) }
        if app == .obsidian { check(config.activates && !config.createsNewApplicationInstance) }
        if app == .firefox { check(!config.activates && config.createsNewApplicationInstance) }
    }
    var r = try Rig()
    try r.finish(.acquire)
    let origin = LaunchOrigin(r.desk, sequence: 9, pointer: nil, activation: 4, at: 1, expires: 50)
    let ticket = LaunchMatch(process: 1024, birth: 530, origin: origin, previous: [1, 2, 3])
    let new = r.window(5)
    check(try ticket.unique([r.a, new], tick: 49) == new)
    check(try ticket.unique([r.b], tick: 1) == nil)
    refuses { _ = try ticket.unique([r.d, new], tick: 49) }
    refuses { _ = try ticket.unique([new], tick: 50) }
    let reused = ManagedWindow(id: new.id, alias: 5, process: 1024, birth: 531)
    refuses { _ = try ticket.unique([reused], tick: 32) }
    check(try origin.resolve(on: r.desk, tick: 2, intent: 9, activation: 4).1)
    check(try !origin.resolve(on: r.desk, tick: 2, intent: 10, activation: 4).1)
    check(try !origin.resolve(on: r.desk, tick: 2, intent: 9, activation: 5).1)
    let stamp = FocusStamp(r.a, activation: 4)
    for action in [Command.close, .move(.down), .send(4), .float, .focus(.right), .solo, .fullscreen, .launch(.yazi)] {
        check(stamp.permits(action, focused: r.a, activation: 4))
        check(!stamp.permits(action, focused: r.a, activation: 6))
        check(!stamp.permits(action, focused: r.b, activation: 4))
        check(!stamp.permits(action, focused: nil, activation: 4))
    }
    check(!FocusStamp(nil, activation: 9).permits(.close, focused: nil, activation: 9))
    // A launcher choice survives the launcher handing activation back. Window actions still need that window.
    let chosen = FocusStamp(r.a, activation: 4, chosen: true)
    for launch in [Command.open("com.example.app"), .terminal("/"), .launch(.firefox)] {
        check(chosen.permits(launch, focused: r.b, activation: 6) && !stamp.permits(launch, focused: r.a, activation: 6))
    }
    for action in [Command.close, .float, .solo, .fullscreen] {
        check(chosen.permits(action, focused: r.a, activation: 6))
        check(!chosen.permits(action, focused: r.b, activation: 6) && !chosen.permits(action, focused: nil, activation: 4))
    }
    check(!FocusStamp(nil, activation: 4, chosen: true).permits(.close, focused: nil, activation: 4))
    check(FocusStamp(nil, activation: 9).permits(.launch(.ghostty), focused: nil, activation: 9))
    try r.key(.workspace(1))
    check(try !origin.resolve(on: r.desk, tick: 6, intent: 9, activation: 4).1)
    let old = r.a
    r.frames[old] = nil
    try r.finish(.gone(old))
    try r.key(.workspace(20))
    let (edge, focus) = try origin.resolve(on: r.desk, tick: 26, intent: 10, activation: 4)
    check(edge.anchor == nil && !focus)
    r.frames[new] = Rect(14, 14, 221, 144)
    let result = try r.finish(.arrived(new, origin.home, edge, floating: false))
    check(result.attention == nil && r.desk.selected == 20 && r.desk.home(new) == Slot.id(1))
    refuses { _ = try origin.resolve(on: r.desk, tick: 50, intent: 9, activation: 4) }
    try checkMoonlight()
    try checkDwindle()
    checkLanding()
    try checkCrossDisplayLaunch()
    try checkProfiles()
    print("PASS · launch origin, expired and reused tickets, no late attention, synthetic profile routing")
}

private func checkProfiles() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
    let groups = root.appendingPathComponent("Profile Groups")
    try fm.createDirectory(at: groups, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    let team = root.appendingPathComponent("Profiles/Workspace One")
    try fm.createDirectory(at: team, withIntermediateDirectories: true)
    check(try LaunchSpec.terminalArguments(.application, home: root) == [])
    refuses { _ = try LaunchSpec.terminalArguments(.xdg, home: root) }
    let terminal = root.appendingPathComponent(".config/ghostty/config.ghostty")
    try fm.createDirectory(at: terminal.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("fixture".utf8).write(to: terminal)
    check(try LaunchSpec.terminalArguments(.xdg, home: root) ==
        ["--config-default-files=false", "--config-file=" + terminal.path])
    check(DesktopTerminal.halcyon(home: root) == nil)
    let hal = root.appendingPathComponent(".local/bin/hal")
    try fm.createDirectory(at: hal.deletingLastPathComponent(), withIntermediateDirectories: true)
    check(fm.createFile(atPath: hal.path, contents: nil, attributes: [.posixPermissions: 0o755]))
    check(DesktopTerminal.halcyon(home: root)?.suffix(2) == ["-e", hal.path])
    var db: OpaquePointer?
    let path = groups.appendingPathComponent("demo.sqlite").path
    check(sqlite3_open(path, &db) == SQLITE_OK)
    defer { sqlite3_close(db) }
    func run(_ sql: String) { check(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK) }
    run("CREATE TABLE Profiles (path TEXT, name TEXT)")
    run("INSERT INTO Profiles VALUES('Profiles/Workspace One', 'Decoy')")
    refuses { _ = try LaunchSpec.selected(named: "Workspace", root) }
    run("INSERT INTO Profiles VALUES('Profiles/Workspace One', 'Workspace')")
    check(try LaunchSpec.selected(named: "Workspace", root).path == team.path)
    run("INSERT INTO Profiles VALUES('Profiles/Workspace One', 'Workspace')")
    refuses { _ = try LaunchSpec.selected(named: "Workspace", root) }
    run("DELETE FROM Profiles")
    run("INSERT INTO Profiles VALUES('../', 'Workspace')")
    refuses { _ = try LaunchSpec.selected(named: "Workspace", root) }
    refuses { _ = try LaunchSpec.selected(named: "$(false)", root) }
}

private func checkLanding() {
    var state = LandingState()
    check(state.check(receiving: false, at: 0) == .none)
    check(state.select(3) && state.slot == 3)
    check(state.check(receiving: true, at: 1_000_000_000) == .none)
    // Start the grace interval on loss of attention even after a long stay.
    check(state.check(receiving: false, at: 20_000_000_000) == .reconcile)
    check(!state.select(3))
    check(state.check(receiving: false, at: 20_449_999_999) == .reconcile)
    check(state.check(receiving: false, at: 20_450_000_000) == .expire)
    // An empty slot on the other bank must move the launch window.
    check(state.select(18) && state.slot == 18)
    check(state.check(receiving: false, at: 21_000_000_000) == .reconcile)
    check(state.check(receiving: true, at: 21_300_000_000) == .none)
    check(state.check(receiving: false, at: 21_500_000_000) == .reconcile)
    // A verified arrival retires the panel before the next deadline.
    check(state.select(nil))
    check(state.check(receiving: false, at: 23_000_000_000) == .none)
}

private func checkMoonlight() throws {
    let local = ForegroundGuard("com.mitchellh.ghostty")
    let stream = ForegroundGuard("com.moonlight-stream.Moonlight")
    let locked = ForegroundGuard("com.apple.loginwindow")
    check(ForegroundGuard("com.moonlight-stream.MoonlightHelper") == .local)
    check(local.refusal() == nil && stream.refusal() == .remoteInput)
    for recorded in [false, true] {
        check(stream.canRejoin(checkpoint: recorded) == recorded)
        check(!locked.canRejoin(checkpoint: recorded) && !local.canRejoin(checkpoint: recorded))
    }
    check(locked.refusal() == .unsafeSession && locked.refusal(running: true) == .unsafeSession)
    check(!stream.allowsFocus(onStream: false, workspace: false))
    check(!local.allowsFocus(onStream: true, workspace: false))
    check(!locked.allowsFocus(onStream: true, workspace: true))
    check(local.allowsFocus(onStream: false, workspace: false))
    var allowed = 0
    for command in Command.available {
        check(local.allows(command) && !locked.allows(command))
        if case .workspace = command {
            check(stream.allows(command))
            allowed += 1
        } else { check(!stream.allows(command)) }
    }
    check(allowed == 20)
    let receiver = OwnerInbox()
    let baseline = try Rig()
    let sink = Simulation()
    sink.frames = baseline.frames
    let session = Transactions(baseline.desk, sink)
    try session.apply(.acquire)
    let focus = FocusStamp(session.desk.selection, activation: 7)
    let revision = session.desk.layout.version.revision
    check(!receiver.offer(.close, at: 5, pointer: nil, focus: focus, foreground: stream))
    check(!receiver.offer(.workspace(4), at: 5, pointer: nil, focus: focus, foreground: locked))
    check(receiver.offer(.workspace(1), at: 6, pointer: nil, focus: focus, home: 1,
                         revision: revision, foreground: stream))
    let routed = receiver.take()!
    check(routed.destination == 1 && !session.repeatsSelection(routed) && receiver.counts.fromStream == 1)
    check(receiver.offer(.workspace(1), at: 7, pointer: nil, focus: focus, home: 1, revision: revision))
    check(session.repeatsSelection(receiver.take()!) && receiver.counts.received == 2 && receiver.counts.fromStream == 1)

    // Model a locally routed command or rail click. Selecting the stream
    // and returning must work on either the folded or dual-screen desktop.
    for fold in [true, false] {
        let r = try Rig(fold: fold)
        let frames = Simulation()
        frames.frames = r.frames
        let tx = Transactions(r.desk, frames)
        try tx.apply(.acquire)
        var baseline = frames.frames
        if fold {
            // The imported secondary window starts at external size. Once
            // shown on the laptop it parks with its new laptop dimensions.
            baseline[r.d] = try r.screens[0].park(r.screens[0].work, avoiding: r.screens)
        }
        for _ in 0..<4 {
            check(local.allows(.workspace(11)) && local.allowsFocus(onStream: true, workspace: true))
            let enter = try tx.apply(.owner(OwnerIntent(.workspace(11))))
            check(enter.attention == r.d && tx.desk.exposed(r.d))
            check(frames.frames[r.d] == r.screens[fold ? 0 : 1].work)
            let committed = tx.commits, writes = frames.submitted
            // The previous check terminated on the first active tick.
            for _ in 0..<60 {
                check(stream.refusal(running: true) == nil)
                check(!stream.allows(.close) && !stream.allows(.launch(.yazi)))
            }
            check(tx.commits == committed && frames.submitted == writes)
            check(stream.allows(.workspace(1)) && stream.allowsFocus(onStream: false, workspace: true))
            let leave = try tx.apply(.owner(OwnerIntent(.workspace(1))))
            check(leave.attention == r.a && tx.desk.exposed(r.a) && !tx.uncertain)
            check(frames.frames == baseline && local.refusal(running: true) == nil)
            check(tx.desk.home(r.d) == Slot.id(11) && tx.desk.exposed(r.d) == !fold)
        }
    }
    print("PASS · simulated Moonlight across both banks, no hover or app authority, locked session refused")
}

private func checkDwindle() throws {
    for side in Side.allCases {
        let r = try Rig(), frames = Simulation()
        frames.frames = r.frames
        let tx = Transactions(r.desk, frames)
        try tx.apply(.acquire)
        let external = side == .left || side == .right
        if external { try tx.apply(.noticed(r.d)) }
        let target = external ? r.d : r.a
        let original = frames.frames
        let panel = r.screens[external ? 1 : 0].panel
        // Wide external at a negative origin, tall built-in at 2x.
        // Exact midpoints must choose right and down.
        let x = external ? (side == .left ? -961 : -960) : 700
        let y = external ? 0 : (side == .up ? 1073 : 1074)
        let sample = PointerSample(x, y, on: panel.id, at: 100)
        let origin = LaunchOrigin(tx.desk, sequence: 7, pointer: sample, activation: 5,
                                  at: 102, expires: 6_000_000_000)
        let late = UInt64(810_000_000)
        let (hint, attention) = try origin.resolve(on: tx.desk, tick: late, intent: 7, activation: 6)
        check(hint.direction == side && hint.anchor == target.id && !attention)
        let stale = LaunchOrigin(tx.desk, sequence: 7, pointer: sample, activation: 5,
                                 at: 400_000_000, expires: 6_000_000_000)
        check(try stale.resolve(on: tx.desk, tick: late, intent: 7, activation: 5).0.direction == nil)

        frames.sequence = late
        let new = r.window(5)
        frames.frames[new] = Rect(200, 200, 352, 330)
        let inserted = try tx.apply(.arrived(new, origin.home, hint, floating: false))
        check(inserted.attention == nil && inserted.changed == 2 && tx.visibleSplits == 1)
        let low = external ? Rect(-1920, -66, 960, 1046) : Rect(0, 34, 700, 503)
        let high = external ? Rect(-960, -66, 960, 1046) : Rect(0, 537, 700, 503)
        let first = side == .left || side == .up
        check(frames.frames[new] == (first ? low : high))
        check(frames.frames[target] == (first ? high : low))
        for (id, frame) in original where id != target { check(frames.frames[id] == frame) }
        check(try origin.resolve(on: tx.desk, tick: late + 4, intent: 7, activation: 5).0.direction == nil)
        frames.frames[new] = nil
        try tx.apply(.gone(new))
        check(frames.frames == original)
    }
    print("PASS · four delayed dwindle directions, midpoint ties, both scales, sibling stability and collapse")
}

private func checkCrossDisplayLaunch() throws {
    let ms: UInt64 = 1_000_000
    var r = try Rig()
    try r.finish(.acquire)
    try r.key(.workspace(12))
    let other = r.window(51)
    r.frames[other] = Rect(-1500, 100, 410, 350)
    try r.finish(.arrived(other, 12, Placement(), floating: false))
    try r.key(.workspace(5))
    check(r.desk.visible == [5, 12] && r.desk.selection == nil && r.desk.exposed(other))
    let id = r.window(52).id
    let terminal = ManagedWindow(id: id, alias: 52, process: 1234, birth: 70)
    let point = PointerSample(-900, 120, on: r.screens[1].panel.id, at: 0)
    let origin = LaunchOrigin(r.desk, sequence: 11, pointer: point, activation: 8, at: 1, expires: 6_000 * ms)
    let ticket = LaunchMatch(process: terminal.process, birth: terminal.birth, origin: origin, previous: [51])
    let launch = LandingLaunch(ticket)!
    let delay = 640 * ms
    let matches = launch.matches(slot: 5, intent: 11, pid: 1234, born: 70, at: delay)
    check(matches)
    for i in 0..<5 {
        check(!launch.matches(slot: i == 0 ? 12 : 5, intent: i == 1 ? 12 : 11,
                              pid: i == 2 ? 1235 : 1234, born: i == 3 ? 71 : 70, at: i == 4 ? 6000 * ms : delay))
    }
    var panel = LandingState()
    check(panel.select(5) && panel.check(receiving: false, at: 10 * ms) == .reconcile)
    // Reproduce the previous 450 ms stop, then replay with the callback
    // identity. An arbitrary foreground application never gets more time.
    check(panel.check(receiving: false, at: 460 * ms) == .expire)
    check(panel.check(receiving: false, at: delay, matchedLaunch: matches) == .awaitLaunch)
    check(panel.check(receiving: false, at: delay, matchedLaunch: false) == .expire)
    var stalled = panel
    check(stalled.check(receiving: false, at: 1_210 * ms, matchedLaunch: true) == .launchExpired)
    let preserved = r.frames[other]
    let original = r
    for navigated in [false, true] {
        r = original
        let sequence: UInt64 = navigated ? 12 : 11
        if navigated { try r.key(.workspace(12)) }
        let (hint, attention) = try origin.resolve(on: r.desk, tick: delay, intent: sequence, activation: 9)
        check(try ticket.unique([other, terminal], tick: delay) == terminal && !attention)
        r.frames[terminal] = Rect(-1200, 50, 810, 620)
        r.seq = delay
        let placed = try r.finish(.arrived(terminal, origin.home, hint, floating: false))
        check(placed.attention == nil && r.desk.selected == (navigated ? 12 : 5))
        check(r.desk.home(terminal) == Slot.id(5) && r.frames[terminal] == r.screens[0].work)
        check(r.frames[other] == preserved && r.desk.home(other) == Slot.id(12))
    }
    check(panel.select(nil) && panel.check(receiving: false, at: 1_210 * ms) == .none)
    check(TrialError.failure(.drift) == .changedFrame && TrialError.failure(.noReadback) == .readback)
    check(TrialError.failure(.identityChanged) == .inventory && TrialError.failure(.noTarget) == .noTarget)
    print("PASS · parked cursor on 12, launch from 5, 640 ms delay, exact process only, no stale attention")
}
