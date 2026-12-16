import DesktopCore
import Foundation
import OwnerDesktop
import SQLite3
import WindowPlanner
import WindowSession

func checkLaunch() throws {
    var r = try Rig()
    try r.finish(.acquire)
    let origin = LaunchOrigin(r.desk, sequence: 9, pointer: nil, activation: 4, expires: 50)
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
    check(ForegroundGuard.refusal("com.moonlight-stream.Moonlight") == .remoteInput)
    check(ForegroundGuard.refusal("com.apple.loginwindow") == .unsafeSession)
    check(ForegroundGuard.refusal("com.mitchellh.ghostty") == nil)
    check(ForegroundGuard.refusal("com.moonlight-stream.MoonlightHelper") == nil)
    checkLanding()
    try checkProfiles()
    print("PASS · launch origin, expired and reused tickets, no late attention, synthetic profile routing")
}

private func checkProfiles() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
    let groups = root.appendingPathComponent("Profile Groups")
    let config = root.appendingPathComponent("config.sh")
    try fm.createDirectory(at: groups, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    let team = root.appendingPathComponent("Profiles/Workspace One")
    try fm.createDirectory(at: team, withIntermediateDirectories: true)
    try "firefox_default_profile_name='Workspace'\n".write(to: config, atomically: false, encoding: .utf8)
    var db: OpaquePointer?
    let path = groups.appendingPathComponent("demo.sqlite").path
    check(sqlite3_open(path, &db) == SQLITE_OK)
    defer { sqlite3_close(db) }
    func run(_ sql: String) { check(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK) }
    run("CREATE TABLE Profiles (path TEXT, name TEXT)")
    run("INSERT INTO Profiles VALUES('Profiles/Workspace One', 'Decoy')")
    refuses { _ = try LaunchSpec.selected(config, root) }
    run("INSERT INTO Profiles VALUES('Profiles/Workspace One', 'Workspace')")
    check(try LaunchSpec.selected(config, root).path == team.path)
    run("INSERT INTO Profiles VALUES('Profiles/Workspace One', 'Workspace')")
    refuses { _ = try LaunchSpec.selected(config, root) }
    run("DELETE FROM Profiles")
    run("INSERT INTO Profiles VALUES('../', 'Workspace')")
    refuses { _ = try LaunchSpec.selected(config, root) }
    try "firefox_default_profile_name=$(false)\n".write(to: config, atomically: false, encoding: .utf8)
    refuses { _ = try LaunchSpec.selected(config, root) }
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
