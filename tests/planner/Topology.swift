import DesktopCore
import WindowPlanner

func checkTopology(storage: Storage, report: inout Report) throws {
    let a = win(1), b = win(2), q = win(3)
    let left = screen()
    let right = screen(2, builtIn: false, main: false, model: "Studio", scale: 1,
                       rect: .init(-1920, 100, 1920, 1080))
    let seeds = storage.bankSeeds(except: [nine, fourteen]) + [
        blank(nine, .owner, a), blank(fourteen, .owner, b), blank(agent, .allocated, q),
        blank(park, .internalCandidate, win(4)), blank(stash, .internalCandidate, win(5)),
    ]
    var state = try LayoutState(
        session: session, epoch: 1, policy: LayoutPolicy(externalPrefix: "Studio"),
        panels: storage.order([left, right]), seeds: storage.order(seeds),
        remembered: [.external: fourteen], selected: nine)
    let homes = state.trees.mapValues(\.members)
    func verify(_ label: String, _ slot: SpaceID, _ secondary: SpaceID? = nil) throws {
        let visible = state.visible.sorted { $0.key.generation < $1.key.generation }
        let slots = visible.map { $0.value }
        try require(slots == [slot] + (secondary.map { [$0] } ?? []), "\(label) \(slots)")
        try require(state.trees.count == 23 && state.trees.mapValues(\.members) == homes, "lost membership")
        try require(state.trees[stash]?.space.kind == .internalCandidate && state.panel(for: park) == nil,
                    "internal leakage")
        for id in state.policy.banks.flatMap(\.slots) {
            try require(state.panel(for: id) != nil && state.trees[id]?.space.kind == .owner, "owner bank")
        }
        let records = try state.trees.keys.sorted().map { id -> String in
            guard let tree = state.trees[id] else { throw Failure("workspace lost") }
            return try "\(id.rawValue)@\(state.panel(for: id)?.id.generation ?? 0)#\(tree.version) \(describe(tree))"
        }
        let views = visible.map { "\($0.key.generation)=\($0.value.rawValue)" }
        report.canonical.append("\(label) \(views) \(records)")
    }
    try verify("paired", nine, fourteen)
    let old = state
    let oldEdit = LayoutEdit.insert(win(6), fourteen, .init())
    let stale = try proposal(old, oldEdit)
    try advance(&state, .screens([left]))
    try verify("fold", nine)
    try rejects(.refused(.stalePlan)) {
        _ = try stale.applying(to: state, observation: observe(old, for: oldEdit), policy: old.policy)
    }
    try advance(&state, .navigate(fourteen))
    try verify("switch", fourteen)
    let nav = state.version.navigation
    try advance(&state, .navigate(fourteen))
    try require(state.version.navigation == nav + 1, "repeated navigation failed to supersede attention")
    try rejects(.refused(.staleIdentity)) { _ = try proposal(state, .screens([left, right])) }
    let recycled = screen(3, number: 2, builtIn: false, main: false, model: "Studio", scale: 1,
                          rect: right.usable)
    try advance(&state, .screens(storage.order([left, recycled])))
    try verify("reconnect", nine, fourteen)
    try require(state.panel(for: fourteen)?.id == recycled.id, "recycled display alias matched stale generation")
    try rejects(.refused(.stalePlan)) {
        _ = try stale.applying(to: state, observation: observe(state, for: oldEdit), policy: state.policy)
    }
    try advance(&state, .navigate(nine))
    let both = state
    let primaryLost = screen(3, number: 2, builtIn: false, main: true, model: "Studio", scale: 1,
                             rect: right.usable)
    try advance(&state, .screens([primaryLost]))
    try verify("lost primary", fourteen)
    try require(state.selected == fourteen && state.panel(for: nine) == primaryLost, "external-only fallback")
    report.trace.append(try """
        loss of primary  visible owner.9 + owner.14 → owner.14  no activation
          before  owner.9   \(describe(both.trees[nine]!))
                  owner.14  \(describe(both.trees[fourteen]!))
          after   owner.9   \(describe(state.trees[nine]!))  hidden
                  owner.14  \(describe(state.trees[fourteen]!))  visible
        """)
    state = both
    try advance(&state, .allocate(agent, recycled.id))
    try verify("allocated", nine, agent)
    let agentEdit = LayoutEdit.insert(win(7), agent, .init())
    let agentPlan = try proposal(state, agentEdit)
    let loss = try advance(&state, .screens([left]))
    try verify("agent unplug", nine)
    try require(loss.notes.contains(.displaySuspended) && state.allocations.isEmpty, "lost grant retained")
    try require(state.placed(q, in: agent)?.display == nil && state.placed(q, in: agent)?.visible == false,
                "agent fell back onto owner")
    try rejects(.refused(.suspended)) { _ = try proposal(state, agentEdit) }
    let again = screen(4, number: 2, builtIn: false, main: false, model: "Studio")
    try advance(&state, .screens(storage.order([left, again])))
    try verify("agent reconnect", nine, fourteen)
    try require(state.allocations.isEmpty && state.placed(q, in: agent)?.frame == nil, "lease restored")
    try rejects(.refused(.stalePlan)) {
        _ = try agentPlan.applying(to: state, observation: observe(state, for: agentEdit), policy: state.policy)
    }
    let renumbered = screen(4, number: 17, builtIn: false, main: false, model: "Studio")
    let peer = screen(5, builtIn: false, main: false, model: "Studio")
    try advance(&state, .screens(storage.order([left, renumbered, peer])))
    try require(state.panel(for: fourteen) == renumbered, "lost proven binding through renumbering")
    let unproven = screen(6, builtIn: false, main: false, model: "Studio")
    try rejects(.needsEvidence(.displayBinding)) { _ = try proposal(state, .screens([peer, unproven, left])) }
    try rejects(.needsEvidence(.displayLoss)) { _ = try proposal(state, .screens([])) }
    let mainOnly = screen(7, builtIn: false, main: true, model: "Main")
    let empty = try LayoutState(session: session, epoch: 1, policy: .init(), panels: [mainOnly])
    try require(empty.visible[mainOnly.id] == SpaceID("owner.1") && empty.trees.count == 20, "empty main-only")
    try require(empty.trees.values.allSatisfy { $0.members.isEmpty }, "phantom occupancy")
    let matched = try LayoutState(session: session, epoch: 1, policy: .init(externalPrefix: "Stud"),
        panels: storage.order([left, peer, screen(6, builtIn: false, main: false, model: "Other")]))
    try require(matched.panel(for: fourteen) == peer, "configured preference")
}

// Three banks follow the arrangement left to right. A missing display
// folds its bank onto the previous one, which keeps what it showed.
func checkThreeBanks() throws {
    func slot(_ n: Int) -> SpaceID { SpaceID("owner.\(n)") }
    let policy = LayoutPolicy(banks: [
        Bank(.laptop, slots: (1...10).map(slot)), Bank(.external, slots: (11...15).map(slot)),
        Bank(.secondExternal, slots: (16...20).map(slot)),
    ])
    for roles in [[Bank.Role.laptop, .secondExternal], [.external, .laptop], [.laptop, .secondExternal, .external]] {
        let banks = roles.enumerated().map { Bank($1, slots: [slot($0 + 1)]) }
        try rejects(.refused(.policy)) { _ = try LayoutState(session: session, epoch: 1,
                                                              policy: LayoutPolicy(banks: banks), panels: [screen()]) }
    }
    let laptop = screen()
    // Pixel origins compare only in points: 900 at 2x lies left of 1000 at 1x.
    let left = screen(2, builtIn: false, main: false, model: "A", scale: 2, rect: .init(1800, 0, 3840, 2160))
    let right = screen(3, builtIn: false, main: false, model: "B", scale: 1, rect: .init(1000, -1440, 2560, 1440))
    var state = try LayoutState(session: session, epoch: 1, policy: policy, panels: [right, laptop, left],
                                remembered: [.external: slot(12), .secondExternal: slot(18)], selected: slot(3))
    try require(state.visible == [laptop.id: slot(3), left.id: slot(12), right.id: slot(18)], "three displays")
    try advance(&state, .navigate(slot(19)))
    try require(state.visible[right.id] == slot(19) && state.selected == slot(19), "third bank navigation")
    try advance(&state, .screens([laptop, left]))
    try require(state.panel(for: slot(19))?.id == left.id && state.visible == [laptop.id: slot(3), left.id: slot(12)]
                && state.selected == slot(3), "right display folds onto the left")
    try advance(&state, .navigate(slot(17)))
    try require(state.visible[left.id] == slot(17) && state.selected == slot(17), "folded bank stays addressable")
    try advance(&state, .screens([laptop]))
    try require(state.visible == [laptop.id: slot(3)] && state.panel(for: slot(17))?.id == laptop.id, "laptop only")
    // Reconnected displays restore each bank's last workspace. Moving the
    // left display to the far right swaps the external banks.
    let back = screen(4, builtIn: false, main: false, model: "A", scale: 2, rect: .init(1800, 0, 3840, 2160))
    let other = screen(5, builtIn: false, main: false, model: "B", scale: 1, rect: .init(1000, -1440, 2560, 1440))
    try advance(&state, .screens([laptop, back, other]))
    try require(state.visible == [laptop.id: slot(3), back.id: slot(12), other.id: slot(17)], "reconnect")
    let moved = screen(4, builtIn: false, main: false, model: "A", scale: 2, rect: .init(8000, 0, 3840, 2160))
    try advance(&state, .screens([laptop, moved, other]))
    try require(state.panel(for: slot(12))?.id == other.id && state.panel(for: slot(17))?.id == moved.id
                && state.visible == [laptop.id: slot(3), other.id: slot(12), moved.id: slot(17)], "rearranged")
    // One external display shows the selection when it belongs to either external bank.
    let single = try LayoutState(session: session, epoch: 1, policy: policy, panels: [laptop, left], selected: slot(16))
    try require(single.visible == [laptop.id: slot(1), left.id: slot(16)], "one external display")
}
