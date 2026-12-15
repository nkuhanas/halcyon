// The historical receiver labels remain data. These routes create typed,
// in-memory actions only. The UI and replay do not interpret shell commands.
struct Route: Sendable {
    let id: String
    let title: String
    let action: DesktopAction?
    let warning: String?
    var inputs: [SceneChord] = []

    init(_ id: String, _ title: String, _ action: DesktopAction?, warning: String? = nil) {
        self.id = id
        self.title = title
        self.action = action
        self.warning = warning
    }
}

enum Registry {
    static let routes: [Route] = {
        var table: [Route] = []
        func add(_ id: String, _ title: String, _ action: DesktopAction?, _ transport: String,
                 _ position: Int, _ label: String, both: Bool = false, stride: Int = 1, warning: String? = nil) {
            var entry = Route(id, title, action, warning: warning)
            for offset in 0...(both ? 1 : 0) {
                let physical = both ? (offset == 0 ? "Caps+" : "Option+") + label : label
                entry.inputs.append(SceneChord(position: position + offset * stride, label: physical,
                    transport: transport, action: title, warning: warning))
            }
            table.append(entry)
        }

        add("window.close", "Close window", .close, "ctrl-alt-f13", 152, "Physical Command+W")
        let laptop = [
            "ctrl-alt-f14", "ctrl-alt-f15", "ctrl-alt-f16", "ctrl-alt-f17", "ctrl-alt-f18",
            "ctrl-alt-f19", "ctrl-alt-f20", "ctrl-alt-shift-f13", "ctrl-alt-shift-f14", "alt-cmd-shift-f14",
        ]
        let sendLaptop = [
            "ctrl-alt-shift-f15", "ctrl-alt-shift-f16", "ctrl-alt-shift-f17", "ctrl-alt-shift-f18",
            "ctrl-alt-shift-f19", "ctrl-alt-shift-f20", "ctrl-alt-cmd-f13", "ctrl-alt-cmd-f14",
            "ctrl-alt-cmd-f15", "alt-cmd-shift-f15",
        ]
        let external = [
            "ctrl-cmd-f18", "ctrl-cmd-f19", "ctrl-cmd-f20", "ctrl-cmd-shift-f13", "ctrl-cmd-shift-f14",
            "ctrl-cmd-shift-f15", "ctrl-cmd-shift-f16", "ctrl-cmd-shift-f17", "ctrl-cmd-shift-f18",
            "alt-cmd-shift-f16",
        ]
        let sendExternal = [
            "ctrl-cmd-shift-f19", "ctrl-cmd-shift-f20", "alt-cmd-f13", "alt-cmd-f14", "alt-cmd-f15",
            "alt-cmd-f16", "alt-cmd-f17", "alt-cmd-f18", "alt-cmd-f19", "alt-cmd-shift-f17",
        ]
        for i in 0..<10 {
            let key = (i + 1) % 10
            add("workspace.\(i + 1)", "Select workspace \(i + 1)", .select(i + 1), laptop[i], 154 + i * 2,
                "Physical Command+\(key)")
            add("send.\(i + 1)", "Send to workspace \(i + 1)", .send(i + 1), sendLaptop[i], 155 + i * 2,
                "Physical Command+Shift+\(key)")
            add("workspace.\(i + 11)", "Select workspace \(i + 11)", .select(i + 11), external[i],
                107 + i * 4, "\(key)", both: true, stride: 2)
            add("send.\(i + 11)", "Send to workspace \(i + 11)", .send(i + 11), sendExternal[i],
                108 + i * 4, "Shift+\(key)", both: true, stride: 2)
        }
        for (i, direction) in Direction.allCases.enumerated() {
            let key = ["H", "J", "K", "L"][i]
            add("focus.\(direction.rawValue)", "Focus \(direction.rawValue)", .focus(direction),
                "ctrl-alt-cmd-f\(16 + i)", 53 + i, "Caps+\(key)")
            add("move.\(direction.rawValue)", "Move \(direction.rawValue)", .move(direction),
                i == 0 ? "ctrl-alt-cmd-f20" : "ctrl-alt-cmd-shift-f\(12 + i)", 57 + i, "Caps+Shift+\(key)")
        }
        add("window.fullscreen", "Workspace fullscreen", .fullscreen, "ctrl-alt-cmd-shift-f20", 61, "F", both: true)
        add("window.solo", "Toggle solo", .solo, "alt-cmd-shift-f19", 63, "M", both: true)
        add("window.float", "Toggle float", .float, "ctrl-cmd-f13", 65, "V", both: true)
        add("app.ghostty", "Open Ghostty", .ghostty, "ctrl-cmd-f14", 69, "Return", both: true)
        add("app.yazi", "Reveal file in Yazi", .yazi, "ctrl-cmd-f15", 71, "E", both: true)
        add("app.firefox", "Open Firefox profile", nil, "ctrl-cmd-f16", 73, "B", both: true,
            warning: "Profile routing unavailable offline")
        add("app.obsidian", "Open Obsidian", nil, "ctrl-cmd-f17", 75, "O", both: true,
            warning: "No vault adapter in the simulator")

        // Preview-only operations have no physical bindings.
        var controls: [Route] = [
            Route("window.new", "Add window", .newWindow),
            Route("bank.switch", "Switch workspace bank", .switchBank),
            Route("grow", "Grow pane", .resize(5)), Route("shrink", "Shrink pane", .resize(-5)),
            Route("screen", "Attach or remove secondary", .secondary),
            Route("lease.allocate", "Allocate agent workspace", .allocate),
            Route("lease.revoke", "Revoke agent grant", .revoke),
            Route("agent.delay", "Issue a delayed layout", .agentDelay),
            Route("agent.finish", "Complete delayed layout", .agentFinish),
            Route("agent.cancel", "Cancel pending layout", .agentCancel),
            Route("agent.edit", "Verify an agent model edit", .agentEdit),
            Route("agent.partial", "Simulate partial agent layout", .agentFault),
            Route("agent.arrange", "Request agent layout", .agentArrange),
            Route("agent.focus", "Test denied foreground request", .agentFocus),
            Route("task.terminal", "Toggle tmux presentation", .terminal),
            Route("volume.up", "Volume up", .volume(2)), Route("volume.down", "Volume down", .volume(-2)),
            Route("volume.mute", "Mute or unmute", .mute), Route("power.sleep", "Toggle sleep policy", .sleep),
            Route("fault", "Inject partial resize", .fault), Route("source.gap", "Inject observation gap", .sourceGap),
            Route("recover", "Recover confirmed state", .recover),
        ]
        for d in Direction.allCases {
            controls.append(Route("split.\(d.rawValue)", "Split \(d.rawValue)", .split(d)))
        }
        return controls + table
    }()

    static let chords = routes.flatMap(\.inputs).sorted { $0.position < $1.position }
    static let byID = Dictionary(uniqueKeysWithValues: routes.map { ($0.id, $0) })
    static let byPosition = Dictionary(uniqueKeysWithValues: routes.flatMap { r in r.inputs.map { ($0.position, r) } })
    // Only build the palette on demand. Availability is advisory, never
    // permission to bypass the broker at issue or delivery time.
    static func descriptors(for lease: SceneLease) -> [SceneAction] {
        routes.map { route in
            let reason = route.warning ?? route.action.flatMap { blocker($0, lease) }
            return SceneAction(id: route.id, title: route.title, chord: route.inputs.first?.label ?? "",
                               enabled: route.action != nil && reason == nil, reason: reason)
        }
    }

    private static func blocker(_ action: DesktopAction, _ lease: SceneLease) -> String? {
        switch action {
        case .allocate: return lease.allocationReason
        case .revoke, .agentFocus:
            return lease.active ? nil : DesktopFault.noGrant.description
        case .agentCancel:
            return lease.heldIssue == nil ? "No queued or issued layout." : nil
        case .agentFinish:
            return lease.awaitingReadback ? nil : "No issued layout awaiting readback."
        case .agentArrange, .agentEdit, .agentDelay, .agentFault:
            guard lease.active else { return DesktopFault.noGrant.description }
            guard !lease.needsRecovery else { return DesktopFault.uncertain.description }
            return lease.heldIssue == nil ? nil : "Finish or cancel the pending layout first."
        default: return nil
        }
    }

    static func route(_ action: DesktopAction) -> Route? {
        if case .pick = action { return Route("window.pick", "Select window", action) }
        return routes.first { $0.action == action }
    }
}
