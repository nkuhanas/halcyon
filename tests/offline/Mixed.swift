import DesktopCore
import OfflineDesktop
import PlatformSimulator
import WindowPlanner

// Each run restarts from a known scenario. Randomness selects requests only.
// A failure reports the exact seed, run and turn needed for a short replay.
private struct Requests {
    var seed: UInt64
    mutating func pick(_ size: Int) -> Int {
        seed ^= seed >> 12
        seed ^= seed << 25
        seed ^= seed >> 27
        return Int((seed &* 0x2545f4914f6cdd1d) % UInt64(size))
    }

    static let menu: [DesktopAction] = [
        .newWindow, .newWindow, .newWindow, .split(.right), .split(.left), .split(.up), .split(.down),
        .resize(-5), .resize(5), .float, .float, .float, .close, .close, .close, .fullscreen, .solo,
        .focus(.left), .focus(.up), .focus(.right), .focus(.down), .move(.left), .move(.up), .move(.right),
        .move(.down), .switchBank, .secondary, .secondary, .agentArrange, .allocate, .agentFocus, .revoke,
        .agentArrange, .allocate, .yazi, .terminal, .ghostty, .fault, .recover, .recover, .select(9),
        .select(14), .send(9), .send(14), .sourceGap,
    ]

    mutating func next() -> DesktopCommand {
        switch pick(15) {
        case 0...3: .next
        case 7: .ownerInput
        case 4: .run(.select(1 + pick(20)))
        case 5: .run(.send(1 + pick(20)))
        case 6: .run(.pick(UInt64(1 + pick(20))))
        default: .run(Self.menu[pick(Self.menu.count)])
        }
    }
}

private func inspect(_ session: DesktopSession) throws {
    let view = session.scene, state = session.state, platform = session.platform
    try check(view.inputs.attempted == view.inputs.delivered + view.inputs.withheld + view.inputs.superseded
              && session.taskProgress == session.tick, "lost owner turn")
    try check(view.events.count <= 64 && view.metrics.count == 11, "presentation bounds")
    try check(view.slots.filter(\.focused).count == 1 && state.visible.values.contains(state.selected),
              "invalid owner selection")
    if let selected = session.selectedWindow {
        let focused = view.displays.flatMap(\.windows).filter { $0.selected && $0.id == selected.id.generation }
        try check(focused.count == 1, "selection is not visible")
    }
    try check(view.displays.count == state.panels.count && view.displays.contains { $0.number == 1 && !$0.agent },
              "missing owner panel")
    if platform.completeMembership {
        try check(session.readback == platform.confirmed, "unverified confirmation")
    }
    try check(session.activeLease == (view.lease.widget != nil), "widget lifetime")
    if session.activeLease {
        try check(view.displays.first { $0.number == 2 && $0.agent }?.windows.count == 3, "agent isolation")
    } else {
        try check(!view.displays.contains { $0.agent && !$0.windows.isEmpty }, "private content after revocation")
        try check(session.broker.reservations == 0, "leaked reservation")
    }
    var identities = Set<WindowID>()
    for (id, tree) in state.trees {
        let listed = tree.leaves + tree.floating
        try check(Set(listed) == tree.members && listed.count == tree.members.count, "member partition")
        if let selected = tree.selected { try check(tree.window(selected) != nil, "orphaned selection") }
        if let mask = tree.mask { try check(tree.window(mask.target) != nil, "orphaned overlay") }
        var occupied: [PixelRect] = []
        for w in listed {
            try check(identities.insert(w.id).inserted && tree.window(w.id) == w, "window identity")
            guard let placed = state.placed(w, in: id) else { throw CheckFailure("missing placement") }
            guard let area = state.panel(for: id)?.usable else { continue }
            guard let shown = placed.frame, let box = tree.bounds[w.id] else {
                throw CheckFailure("missing geometry")
            }
            for r in [shown, box] {
                try check(r.width >= w.minimum.width && r.height >= w.minimum.height &&
                          r.x >= area.x && r.y >= area.y && r.x + r.width <= area.x + area.width &&
                          r.y + r.height <= area.y + area.height, "outside display or minima")
            }
            if !placed.floating {
                try check(!occupied.contains {
                    box.x + box.width > $0.x && box.y + box.height > $0.y &&
                    box.x < $0.x + $0.width && box.y < $0.y + $0.height
                }, "overlapping tiles")
                occupied.append(box)
            }
        }
    }
    try check(identities == Set(platform.confirmed.windows.map(\.id.id)), "ledger membership")
}

func mixed(runs: Int) throws {
    var requests = Requests(seed: 0xC0D3)
    var turns = 0
    for run in 0..<runs {
        let seed = requests.seed
        let scenario = Scenario.allCases[run % Scenario.allCases.count]
        var session = DesktopSession(scenario: scenario)
        for turn in 1...400 {
            let command = requests.next()
            session.send(command)
            do { try inspect(session) }
            catch {
                throw CheckFailure("\(scenario) seed \(seed) run \(run) turn \(turn) \(command) · \(error)")
            }
            turns += 1
        }
    }
    print("PASS · \(turns) mixed commands across all five scenarios")
}
