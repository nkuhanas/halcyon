import DesktopCore
import OwnerDesktop
import WindowPlanner
import WindowSession

func checkLauncher() throws {
    var rig = try Rig()
    let first = rig.window(5), second = rig.window(6)
    try rig.finish(.acquire)
    try rig.key(.workspace(3))
    for id in [first, second] {
        rig.frames[id] = rig.screens[0].work
        try rig.finish(.arrived(id, 3, Placement(), floating: false))
    }
    let sink = Simulation()
    sink.frames = rig.frames
    sink.sequence = rig.seq + 1
    let tx = Transactions(rig.desk, sink)
    // Going to a window selects its workspace and that window, from anywhere.
    for target in [first, second] {
        try tx.apply(.owner(OwnerIntent(.workspace(1))))
        check(try tx.navigate(3, pick: target.alias, current: { true }) != nil)
        check(tx.desk.selected == 3 && tx.desk.selection == target)
    }
    // Diagnosis and the launcher label see the same floating state the planner holds.
    try tx.apply(.owner(OwnerIntent(.float, target: second)))
    let trace = DeskTrace(tx.desk)
    let pair = trace.windows.filter { [first.alias, second.alias].contains($0.window) }
    check(trace.selected == 3 && trace.focus == second.alias && pair.count == 2)
    check(pair.allSatisfy { $0.slot == 3 && $0.visible } && trace.windows.filter(\.floating).map(\.window) == [second.alias])
    try tx.apply(.owner(OwnerIntent(.float, target: second)))
    check(!DeskTrace(tx.desk).windows.contains(where: \.floating))
    // A window that is no longer there leaves the workspace's own choice.
    try tx.apply(.owner(OwnerIntent(.workspace(1))))
    check(try tx.navigate(3, pick: 999_999, current: { true }) != nil)
    check(tx.desk.selected == 3 && tx.desk.selection == second)

    check(Command.named("launcher.search", slots: []) == .launcher(windows: false))
    check(Command.named("launcher.windows", slots: []) == .launcher(windows: true))
    check(Command.named("launcher.window", slots: []) == nil && Command.named("launcher.open", slots: []) == nil)
    check(Command.window(3, 7).navigation == 3 && Command.workspace(4).navigation == 4 && Command.solo.navigation == nil)
    check(Command.open("com.example.app").launches && Command.launch(.obsidian).launches && !Command.close.launches)

    // Profile routes keep their own launch arguments. Residents and malformed IDs are refused.
    let routes: Set = ["app.ghostty", "app.yazi", "app.obsidian", "window.solo", "workspace.3", "launcher.search"]
    check(LauncherPolicy.launch("com.mitchellh.ghostty", routes: routes) == .launch(.ghostty))
    check(LauncherPolicy.launch("io.halcyon.files", routes: routes) == .launch(.yazi))
    check(LauncherPolicy.launch("org.mozilla.firefox", routes: routes) == .open("org.mozilla.firefox"))
    check(LauncherPolicy.launch("com.example.notes", routes: routes) == .open("com.example.notes"))
    for refused in ["io.halcyon.wm", "io.halcyon.bar", "io.halcyon.input", "example", "../x.app", "com.example.a\n", ""] {
        check(LauncherPolicy.launch(refused, routes: routes) == nil)
    }
    check(LauncherPolicy.action("window.solo", routes: routes, slots: [3]) == .solo)
    check(LauncherPolicy.action("app.halcyon", routes: routes.union(["app.halcyon"]), slots: []) == .launch(.halcyon))
    check(LauncherPolicy.action("app.halcyon", routes: routes, slots: []) == nil)
    check(LauncherPolicy.action("workspace.3", routes: routes, slots: [3]) == .workspace(3))
    for refused in ["window.float", "launcher.search", "app.ghostty", "workspace.4", "send.3"] {
        check(LauncherPolicy.action(refused, routes: routes, slots: [3]) == nil)
    }
    let config = LaunchSpec.configuration(for: .bundle("com.example.notes"), arguments: [])
    check(config.activates && !config.createsNewApplicationInstance && !config.promptsUserIfNeeded)
    let terminal = LaunchSpec.configuration(for: .terminal("/tmp"), arguments: [])
    check(terminal.activates && terminal.createsNewApplicationInstance)
    check(LauncherPolicy.terminal("/", routes: routes) == .terminal("/") && Command.terminal("/").launches)
    for refused in ["relative", "/no/such/directory/halcyon", "/tmp\n", String(repeating: "/a", count: 600)] {
        check(LauncherPolicy.terminal(refused, routes: routes) == nil)
    }
    check(LauncherPolicy.terminal("/", routes: ["app.obsidian"]) == nil)
}
