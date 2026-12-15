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
