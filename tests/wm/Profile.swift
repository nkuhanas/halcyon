import Darwin
import DesktopProfile
import Foundation
import OwnerDesktop
import WindowSession

func checkProfile() throws {
    let fixture = """
        {"version":2,"id":"lab","theme":"catppuccin-mocha","banks":[[1,16],[2,13]],
         "bar":{"left":["clock"],"right":[]},"focusFollowsPointer":false,
         "applicationHomes":{"com.example.test":16},"floating":["com.example.settings"],
         "preserveOnClose":["com.example.chat"],"ghosttyConfig":"application","integrations":[]}
        """
    let data = Data(fixture.utf8)
    let profile = try DesktopProfile.decode(data)
    check(profile.cursorFollowsWorkspace == nil)
    check(try DesktopProfile.decode(Data(fixture.replacingOccurrences(of: #"["clock"]"#, with: #"["clip","clock"]"#).utf8)).bar.left == ["clip", "clock"])
    for enabled in [true, false] {
        let text = fixture.replacingOccurrences(of: #""version":2"#,
                    with: #""version":2,"cursorFollowsWorkspace":\#(enabled)"#)
        let updated = try DesktopProfile.decode(Data(text.utf8))
        check(updated.cursorFollowsWorkspace == enabled && !updated.focusFollowsPointer)
    }
    // The profile's routes and the WM vocabulary must agree exactly.
    let slots = Set(profile.banks.joined())
    let known = Set(Command.available.compactMap { Command.named($0.route, slots: slots)?.route })
    check(profile.routes.allSatisfy { Command.named($0, slots: slots)?.route == $0 })
    check(profile.routes == known.subtracting(["app.firefox"]) && profile.routes.count == 4 + 12 + 3 + 2 + 8)
    check(profile.routes.isSuperset(of: ["workspace.2", "send.16", "nudge.left"]) && !profile.routes.contains("workspace.3"))
    let browser = fixture.replacingOccurrences(of: #""integrations":[]"#,
                                               with: #""integrations":[],"firefoxProfile":"lab""#)
    check(try DesktopProfile.decode(Data(browser.utf8)).routes == known)
    check(!profile.focusFollowsPointer && profile.home(for: "com.example.test") == 16)
    check(profile.floats("com.example.settings") && !profile.floats("any.other"))
    check(profile.protects("com.example.chat") && !profile.protects(nil) && profile.home(for: nil) == nil)
    for (old, new) in [(#""version":2"#, #""version":1"#), ("[2,13]", "[1,13]"), ("\"clock\"", "\"sleep\""),
                       (#""focusFollowsPointer":false"#, #""focusFollowsPointer":false,"bindings":{}"#)] {
        let bad = Data(fixture.replacingOccurrences(of: old, with: new).utf8)
        refuses { _ = try DesktopProfile.decode(bad) }
    }
    for folded in [true, false] {
        var run = try Rig(fold: folded)
        let frame = run.screens[0].work, banks = profile.banks
        run.desk = try OwnerDesk(session: run.session, screens: run.screens, visible: folded ? [1] : [1, 2],
                                 selected: 1, adopting: [Resident(run.a, slot: 1, frame: frame)],
                                 focused: run.a, banks: banks)
        run.frames = [run.a: frame]
        try run.key(.workspace(2))
        check(run.desk.selected == 2 && run.desk.visible == (folded ? [2] : [1, 2]))
        let ledger = try NativeLedger(run.desk, frames: run.frames, login: 9)
        check(try ledger.page(screens: Rig().screens, banks: banks).visible == [1, 2])
        try run.key(.workspace(16))
        check(run.desk.selected == 16 && run.desk.visible == (folded ? [16] : [2, 16]))
        refuses { _ = try run.key(.workspace(18)) }
        check(run.desk.selected == 16 && run.desk.members == [run.a])
    }

    let fm = FileManager.default
    let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
    let digest = ProfileSnapshot.digest(data), base = root.appendingPathComponent(digest)
    try fm.createDirectory(at: base, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    defer { try? fm.removeItem(at: root) }
    let file = base.appendingPathComponent("profile.json"), active = root.appendingPathComponent("active")
    try data.write(to: file)
    try Data(digest.utf8).write(to: active)
    for url in [active, file] { check(chmod(url.path, 0o600) == 0) }
    let snapshot = try ProfileSnapshot.load(root)
    check(snapshot.profile == profile && snapshot.revision == digest)
    check(chmod(file.path, 0o644) == 0)
    refuses { _ = try ProfileSnapshot.load(root) }
    check(chmod(file.path, 0o600) == 0)
    try (data + Data(" ".utf8)).write(to: file)
    refuses { _ = try ProfileSnapshot.load(root) }
    try data.write(to: file)
    try fm.removeItem(at: file)
    try fm.createSymbolicLink(at: file, withDestinationURL: active)
    refuses { _ = try ProfileSnapshot.load(root) }
    check(snapshot.profile == profile)
    print("PASS · isolated profile, sparse shortcuts, reordered banks, folded recovery and immutable snapshot")
}
