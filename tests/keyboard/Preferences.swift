import DesktopProfile
import Foundation
import KeyboardPolicy
import PointerPolicy

func checkPreferences() throws {
    let dir = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = PointerStore(folder: dir)
    let current = try store.installKeyboard(Data(fixture.utf8), id: "first", routes: routes)
    do {
        var draft = current
        try draft.swap("wm.workspace.7", "wm.workspace.17")
        let swapped = try store.saveKeyboard(draft)
        var state = try Keyboard(KeyPlan(swapped.current, routes: routes))
        _ = state.input(.caps, .down, source: 3, flags: [])
        require(state.input(key("7"), .down, source: 3, flags: []) == .invoke(.desktop("workspace.7")), "saved swap")
        do { _ = try store.saveKeyboard(current); require(false, "stale edit") } catch PointerFailure.conflict {}
        var rollback = swapped
        try rollback.swap("wm.workspace.17", "wm.workspace.7")
        let undone = try store.saveKeyboard(rollback)
        require(undone.current == current.current && undone.replacements.isEmpty, "swap is reversible")
        do { try draft.swap("toggleCaps", "wm.send.7"); require(false, "protected role") } catch KeyIssue.action {}
        do { _ = try store.keyboard("../bad", routes: routes); require(false, "path") } catch PointerFailure.invalid {}
        let other = try store.keyboard("second", routes: routes)
        require(other == nil, "profile scoped")
        let mode = dir.appendingPathComponent(ProfileSnapshot.keyboardMarker)
        require(!FileManager.default.fileExists(atPath: mode.path), "save does not enroll")
        try store.enrollKeyboard("first", routes: routes, enabled: true)
        try store.enrollKeyboard("second", routes: routes, enabled: false)
        require(FileManager.default.fileExists(atPath: mode.path), "other profile did not disable")
        try store.enrollKeyboard("first", routes: routes, enabled: false)
        require(!FileManager.default.fileExists(atPath: mode.path), "bypass")
        let status = KeyboardReport(profile: "first", revision: undone.revision, mode: .ready)
        try store.publishKeyboard(status)
        require(store.keyboardStatus() == status, "aggregate status")
    }
    print("PASS · independent profile, swaps, stale editor, reset, offline installation and enrollment")
}
