import Delegation
import OfflineDesktop

func inspectionChecks() throws {
    var desk = DesktopSession()
    try check(desk.inspectAgent() == nil, "ungranted inspection")
    desk.send(.run(.allocate))
    let seat = desk.scene.lease.generation
    guard let initial = desk.inspectAgent(), let revision = initial.models.first?.revision else {
        throw CheckFailure("missing scoped view")
    }
    try check(initial.models.map(\.window) == [11, 12, 13] && initial.sequence == 0
              && initial.latestStatus == nil, "owner row or unrelated operation leaked into inspector")
    desk.send(.run(.agentEdit))
    guard let updated = desk.inspectAgent() else { throw CheckFailure("lost subscription") }
    try check(updated.sequence == 1 && updated.latestStatus == "verified"
              && updated.models.first?.revision == revision + 1
              && initial.models.dropFirst() == updated.models.dropFirst(), "wrong model changed")
    for _ in 0..<9 { desk.send(.run(.agentEdit)) }
    guard let reset = desk.inspectAgent() else { throw CheckFailure("gap lost stream") }
    try check(reset.reseeded && reset.sequence == 0 && reset.models.first?.revision == revision + 10,
              "missing explicit reseed after retention gap")
    try check(desk.inspectAgent()?.reseeded == false, "repeated a prior gap")

    desk.send(.run(.agentDelay))
    let barrier = desk.platformWrites
    let status = desk.inspectAgent()
    try check(status?.awaitingReadback == true && status?.latestStatus == "issued"
              && desk.scene.lease.heldIssue != nil, "missing pending layout")
    desk.send(.ownerInput)
    try check(desk.inputs.delivered == 1, "unrelated pending layout intercepted input")
    desk.send(.run(.agentCancel))
    try check(desk.inspectAgent()?.latestStatus == "effectUnknown"
              && desk.scene.lease.heldIssue == nil && desk.broker.quarantined == 3, "cancel erased an issue")
    desk.send(.run(.agentFinish))
    try check(desk.platformWrites == barrier && desk.scene.events.first?.status == .refused, "stale layout finished")
    desk.send(.run(.recover))
    desk.send(.run(.revoke))
    try check(desk.inspectAgent() == nil, "old grant still visible")
    desk.send(.run(.allocate))
    let next = desk.inspectAgent()
    try check(desk.scene.lease.generation != seat && next?.sequence == 0
              && next?.latestStatus == nil && next?.models == reset.models, "inspection crossed attempts")
    desk.send(.run(.agentDelay))
    desk.send(.run(.agentFinish))
    try check(desk.inspectAgent()?.latestStatus == "verified" && desk.broker.quarantined == 0,
              "independent layout verification missing")

    var queued = DesktopSession(scenario: .revocation)
    try advance(&queued, to: 22)
    let before = queued.platformWrites
    try check(queued.inspectAgent()?.latestStatus == "queued", "missing staged job")
    queued.send(.run(.agentCancel))
    try check(queued.inspectAgent()?.latestStatus == "cancelled" && queued.platformWrites == before
              && queued.scene.lease.outstanding == 1, "queued cancel affected an issued model")
    try advance(&queued, to: 26)
    try check(queued.inspectAgent() == nil && queued.scene.lease.outstanding == 0
              && queued.broker.totals.unknown == 1 && queued.broker.totals.cancelled == 1,
              "cancelled job resurfaced")
    print("PASS · scoped inspection, gap and reseed, cancellation before and after issue, fresh grant")
}

// The recovery reel has authority over exactly the fault it injected.
// Manual commands are allowed while the clock runs.
func interruptedRecoveryReel() throws {
    for start in [0, 6, 24, 31] {
        var desk = DesktopSession(scenario: .recovery)
        try advance(&desk, to: start)
        if !desk.platform.completeMembership { desk.send(.run(.recover)) }
        desk.send(.run(.allocate))
        desk.send(.run(.agentDelay))
        guard let held = desk.scene.lease.heldIssue else { throw CheckFailure("test did not issue layout") }
        let writes = desk.platformWrites
        try advance(&desk, to: 38)
        try check(desk.scene.lease.heldIssue == held && desk.platformWrites == writes
                  && desk.scene.lease.outstanding == 1 && desk.broker.quarantined == 0,
                  "script rescued an unrelated manual issue from turn \(start)")
        desk.send(.run(.agentFinish))
        try check(desk.inspectAgent()?.latestStatus == "verified", "manual issue could not finish")
    }
    for start in [5, 30] {
        var desk = DesktopSession(scenario: .recovery)
        try advance(&desk, to: start)
        try check(!desk.platform.completeMembership, "script stopped injecting the scheduled fault")
        desk.send(.run(.recover))
        desk.send(.run(.fault))
        let separate = desk.platform.fence
        try advance(&desk, to: start == 5 ? 15 : 38)
        try check(!desk.platform.completeMembership && separate == desk.platform.fence,
                  "script recovered a replacement fault")
        desk.send(.run(.recover))
        try check(desk.platform.completeMembership, "manual recovery failed")
    }
    var control = DesktopSession(scenario: .recovery)
    try advance(&control, to: 38)
    try check(control.platform.completeMembership && control.scene.events.filter { $0.title == "Recovered" }.count == 2,
              "uninterrupted scenario recovery failed")
    print("PASS · scripted rescue owns its fault cut, never a replacement failure or manual issue")
}

func grantPalette() throws {
    var desk = DesktopSession()
    func allowed() throws -> Set<String> {
        let actions = desk.scene.actions.filter { $0.id.hasPrefix("lease.") || $0.id.hasPrefix("agent.") }
        try check(actions.count == 9 && actions.allSatisfy { $0.enabled == ($0.reason == nil) },
                  "missing delegate route or refusal reason")
        return Set(actions.filter(\.enabled).map(\.id))
    }
    let available: Set<String> = ["lease.allocate"]
    let ready: Set<String> = ["lease.revoke", "agent.arrange", "agent.delay", "agent.partial", "agent.edit", "agent.focus"]
    let idle = try allowed()
    try check(idle == available, "ungranted commands")
    desk.send(.run(.secondary))
    let offline = try allowed()
    try check(offline.isEmpty, "allocated absent display")
    desk.send(.run(.secondary))
    desk.send(.run(.select(14)))
    let busy = try allowed()
    try check(busy.isEmpty, "allocation would evict the owner")
    desk.send(.run(.select(9)))
    desk.send(.run(.allocate))
    let initial = try allowed()
    try check(initial == ready, "new agent cannot work")
    desk.send(.run(.agentDelay))
    let issued = try allowed()
    try check(issued == ["lease.revoke", "agent.cancel", "agent.finish", "agent.focus"], "conflicting layout available")
    desk.send(.run(.revoke))
    let fenced = try allowed()
    try check(fenced.isEmpty && desk.scene.lease.needsRecovery, "retired grant still offers commands")
    desk.send(.run(.recover))
    let recovered = try allowed()
    try check(recovered == available, "could not allocate after recovery")
    desk = DesktopSession(scenario: .revocation)
    try advance(&desk, to: 22)
    let queued = try allowed()
    try check(queued == issued.subtracting(["agent.finish"]), "queued layout appeared issued")
}
