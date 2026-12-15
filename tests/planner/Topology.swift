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
