import DesktopCore
import WindowPlanner

private func incompleteProjection() throws -> Projection {
    let policy = try DesktopPolicy(
        banks: LayoutPolicy.ownerBanks,
        lifetimes: Dictionary(uniqueKeysWithValues: Facet.allCases.map { ($0, Tick(20)) }))
    var desktop = Desktop(policy: policy, session: session, provider: SourceID("fixture"))
    guard let stamp = desktop.begin(at: 0) else { throw Failure("R1 admission") }
    var observation = Observation(
        version: .value("fixture", at: 1),
        displays: .value([PanelSample(1, builtIn: true, main: true, x: 0, y: 0, width: 800, height: 480)], at: 1),
        placement: .value(policy.slots.map {
            PlacementSample(Space($0, .owner), display: 1, visible: $0 == nine)
        }, at: 1),
        focus: .value(nine, at: 1),
        windows: .reported([], at: 1, priorAge: 0, reason: .indirectPublication))
    observation.publishedCounts = [nine: 2]
    desktop.finish(stamp, with: observation, at: 2)
    let p = desktop.project(ViewScope())
    let view = p.workspaces.first { $0.space.id == nine }
    try require(view?.occupied == nil && view?.reportedOccupied == 2, "R1 partial membership fixture")
    return p
}

func checkRejections() throws {
    let panel = screen()
    let state = try LayoutState(session: session, epoch: 1, policy: .init(), panels: [panel], selected: nine)
    let w = win(1), other = win(2)
    let edit = LayoutEdit.insert(w, nine, .init())
    let cut = observe(state, for: edit)
    func probe(_ expected: PlanError, changing change: (inout LayoutObservation) -> Void) throws {
        var input = cut
        change(&input)
        try rejects(expected) { _ = try proposal(state, edit, cut: input) }
    }
    try probe(.refused(.schema)) { $0.schema = 2 }
    try probe(.refused(.wrongEpoch)) { $0.stamp = Stamp(epoch: 2, sequence: 1) }
    try probe(.refused(.wrongEpoch)) { $0.base.session = SessionID("sibling") }
    try probe(.refused(.outOfOrder)) { $0.stamp = Stamp(epoch: 1, sequence: 0) }
    try probe(.needsEvidence(.outOfOrder)) { $0.stamp = Stamp(epoch: 1, sequence: 2) }
    try probe(.refused(.stalePlan)) { $0.base.topology += 1 }
    try probe(.refused(.stalePlan)) { $0.base.navigation += 1 }
    try probe(.refused(.stalePlan)) { $0.base.revision += 1 }
    try probe(.refused(.conflictingVisibility)) { $0.visible.insert(VisibleSlot(panel.id, fourteen)) }
    try probe(.refused(.conflictingVisibility)) { $0.topology = .conflicting }
    try probe(.needsEvidence(.topology)) { $0.topology = .stale }
    try probe(.needsEvidence(.missingArrival)) { $0.arrivals = [] }
    try probe(.refused(.ambiguousTarget)) { $0.arrivals.append(Arrival(win(1, birth: 2), in: nine)) }
    try probe(.refused(.staleIdentity)) { $0.arrivals = [Arrival(win(1, birth: 3), in: nine)] }
    try probe(.refused(.staleIdentity)) { $0.arrivals = [Arrival(win(1, generation: 2), in: nine)] }
    let projection = try incompleteProjection()
    try probe(.needsEvidence(.completeMembership)) { $0.inventory = .projection(projection) }
    try probe(.needsEvidence(.completeMembership)) { $0.inventory = .trees([:]) }
    var evidence = TreeEvidence(version: 1, members: [], membership: .verified, geometry: .verified)
    var local = cut
    local.inventory = .trees([nine: evidence])
    let only = try proposal(state, edit, cut: local)
    try require(only.next.trees[nine]?.members == [w], "scoped empty insertion")
    try rejects(.refused(.stalePlan)) { _ = try only.applying(to: state, observation: cut, policy: state.policy) }
    try rejects(.refused(.stalePlan)) {
        _ = try only.applying(to: state, observation: local, policy: LayoutPolicy(gap: 2))
    }
    try rejects(.refused(.stalePlan)) { _ = try proposal(only.next, edit, cut: local) }
    for quality in [Quality.stale, .partial, .unavailable] {
        evidence.membership = quality
        try probe(.needsEvidence(.completeMembership)) { $0.inventory = .trees([nine: evidence]) }
    }
    evidence.membership = .verified
    evidence.geometry = .partial
    try probe(.needsEvidence(.geometry)) { $0.inventory = .trees([nine: evidence]) }
    evidence.geometry = .verified
    evidence.members = [other]
    try probe(.refused(.conflictingMembership)) { $0.inventory = .trees([nine: evidence]) }
    evidence.version = 2
    try probe(.refused(.treeVersion)) { $0.inventory = .trees([nine: evidence]) }
    var current = only.next
    let send = LayoutEdit.send(w, from: nine, to: fourteen, .init())
    var sourceOnly = observe(current, for: send)
    sourceOnly.inventory = .trees([nine: TreeEvidence(version: 2, members: [w], membership: .verified, geometry: .verified)])
    try rejects(.needsEvidence(.completeMembership)) { _ = try proposal(current, send, cut: sourceOnly) }
    try advance(&current, .remove(w, nine))
    try rejects(.refused(.staleIdentity)) { _ = try proposal(current, edit) }
    let replacement = win(1, birth: 2, generation: 2)
    try advance(&current, .insert(replacement, nine, .init()))
    try rejects(.refused(.staleIdentity)) { _ = try proposal(current, .remove(w, nine)) }
    try rejects(.refused(.staleIdentity)) { _ = try proposal(current, .pick(win(1, generation: 2), nine)) }
    try rejects(.refused(.staleAnchor)) {
        _ = try proposal(current, .insert(win(3), nine, .init(anchor: w.id, required: true)))
    }
    try rejects(.refused(.duplicateIdentity)) {
        _ = try LayoutState(session: session, epoch: 1, policy: .init(), panels: [panel],
                            seeds: [blank(nine, .owner, w), blank(fourteen, .owner, w)])
    }
    for bad in [
        [1: Node.branch(.horizontal, .half, 1, 2), 2: .leaf(w)],
        [1: .branch(.vertical, .half, 2, 2), 2: .leaf(w)], [1: .leaf(w), 2: .leaf(other)],
        [1: .branch(.vertical, .init(1, 0), 2, 3), 2: .leaf(w), 3: .leaf(other)],
    ] {
        try rejects(.refused(.invalidTree)) {
            _ = try LayoutState(session: session, epoch: 1, policy: .init(), panels: [panel],
                seeds: [WorkspaceTree(space: Space(nine, .owner), root: 1, nodes: bad)])
        }
    }
    try rejects(.refused(.geometry)) {
        _ = try LayoutState(session: session, epoch: 1, policy: .init(),
                            panels: [screen(rect: .init(Int.max, 0, Int.max, 1))])
    }
    try rejects(.refused(.policy)) {
        _ = try LayoutState(session: session, epoch: 1, policy: .init(gap: Int.max), panels: [panel])
    }
}
