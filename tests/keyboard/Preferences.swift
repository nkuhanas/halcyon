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
        let namedStatus = try store.installKeyboard(Data(fixture.utf8), id: "status", routes: routes)
        var status = KeyboardReport(profile: "first", revision: undone.revision, mode: .ready)
        var owner = StreamOwner(parent: getpid())
        let newer = StreamOwner(parent: getpid())
        require(owner.ticket != nil && owner.ticket != newer.ticket, "distinct stream launches")
        try store.stream(owner, active: true)
        owner.remote = false
        try store.stream(owner, active: true, switching: true)
        let local = try store.streamOwner()
        require(local == owner && !owner.remote, "local stream survives refresh")
        do { try store.stream(newer, active: true); require(false, "competing stream") } catch PointerFailure.conflict {}
        try store.stream(newer, active: false)
        try store.stream(newer, active: true)
        do { try store.stream(owner, active: true, switching: true); require(false, "late toggle") }
        catch PointerFailure.conflict {}
        try store.stream(newer, active: false)
        do { try store.stream(owner, active: true, switching: true); require(false, "closed stream resurrected") }
        catch PointerFailure.conflict {}
        do { try store.stream(StreamOwner(parent: -1), active: true); require(false, "invalid stream") }
        catch PointerFailure.conflict {}
        try store.armSelection(change: 300)
        require(store.consumeSelection() == 300 && store.consumeSelection() == nil, "file token consumed once")
        status.streamTicket = newer.ticket
        try store.publishKeyboard(status)
        require(store.keyboardStatus() == status, "aggregate status")
        let stillThere = try store.keyboard("status", routes: routes)
        require(namedStatus == stillThere, "report is outside profile namespace")
    }
    var window = AdmissionWindow()
    require(window.summary == nil, "no synthetic samples")
    for index in 1...19 { window.add(nanoseconds: UInt64(index) * 1_000) }
    require(window.summary?.p95US == nil && window.summary?.p99US == nil, "no unsupported tails")
    window.add(nanoseconds: 20_000)
    require(window.summary?.p95US == 19, "nearest rank")
    for index in 21...300 { window.add(nanoseconds: UInt64(index) * 1_000) }
    let tail = window.summary
    require(tail?.count == 256 && tail?.p50US == 172 && tail?.p95US == 288
        && tail?.p99US == 298 && tail?.maxUS == 300, "bounded WM latency window")
    print("PASS · independent profile, swaps, stale editor, reset, offline installation and enrollment")
}
