import Delegation
import OfflineDesktop
import PlatformSimulator

// Cross the executor outcome with independent owner actions. Attempted display
// loss must fence the lease even when an uncertain frame blocks the detach.
func recoveryGrid() throws {
    let paths: [[DesktopAction]] = [
        [], [.fault], [.secondary], [.fault, .secondary], [.secondary, .secondary],
        [.revoke], [.revoke, .secondary], [.select(14), .secondary], [.select(14), .fault],
        [.select(5), .newWindow], [.fault, .revoke, .secondary],
    ]
    let recoverable: [SimFault] = [
        .ignore, .partial(0), .partial(1), .partial(2), .delay, .unobserved, .lostAcknowledgement,
    ]
    for fault in recoverable + [.resizeOnly] {
        for path in paths {
            do { try exerciseRecovery(fault, path) }
            catch { throw CheckFailure("recovery grid · \(fault) · \(path) · \(error)") }
        }
    }
    print("PASS · \(recoverable.count * paths.count) rescues and fresh edits · \(paths.count) unsafe geometries withheld")
}

private func exerciseRecovery(_ fault: SimFault, _ path: [DesktopAction]) throws {
    var session = DesktopSession()
    session.send(.run(.allocate))
    let (old, scope) = try session.requireLease()
    try session.agentResize(fault: fault)
    guard let first = session.broker.receipts.first else { throw CheckFailure("missing layout receipt") }
    try check(first.targets == scope.windows && first.targets.count == 3, "incomplete affected set")

    for action in path {
        session.send(.run(action))
        switch action {
        case .secondary, .revoke:
            try check(!session.activeLease && session.scene.lease.widget == nil, "grant survived the fence")
        case .fault:
            try check(session.scene.events.first?.status == .unknown, "owner fault did not issue")
        default:
            try check(session.scene.events.first?.status == .verified, "owner action failed")
        }
    }
    let writes = session.platformWrites
    let cut = session.platform.fence.source
    session.send(.run(.recover))
    let expected: LeaseStatus = if case .lostAcknowledgement = fault { .verified } else { .effectUnknown }
    try check(session.broker.receipts.first?.status == expected && session.broker.reservations == 0
              && session.broker.totals.unresolved == 0, "incorrect settlement")

    if case .resizeOnly = fault {
        // A changed size at the old origin is neither the preimage nor the
        // requested placement. Only independent adoption could release this.
        try check(session.scene.events.first?.status == .refused
                  && session.scene.events.first?.detail.contains(SimReason.needsAdoption.rawValue) == true
                  && !session.platform.completeMembership && session.broker.quarantined == first.targets.count,
                  "third geometry was overwritten or dismissed")
        session.send(.run(.agentArrange))
        try check(session.platformWrites == writes && session.broker.totals.admitted == 1,
                  "uncertain layout replayed or overwritten")
        return
    }

    try check(session.scene.events.first?.status == .verified && !session.cleanupPending
              && session.broker.quarantined == 0 && session.platform.completeMembership
              && session.platform.confirmed == session.readback && session.platform.fence.source.sequence > cut.sequence,
              "rescue did not close both ledgers")
    if session.activeLease { session.send(.run(.revoke)) }
    if session.state.panels.count == 1 { session.send(.run(.secondary)) }
    session.send(.run(.select(9)))
    session.send(.run(.allocate))
    let (fresh, replacement) = try session.requireLease()
    try check(fresh.generation != old.generation && replacement.windows == scope.windows
              && !session.broker.active(old) && session.withBroker({ $0.lookup(old, id: first.id) }) == nil,
              "stale authority or substituted siblings")
    let before = session.platformWrites
    try session.agentResize(fault: .normal)
    let last = session.broker.receipts.last
    try check(last?.status == .verified && last?.generation == fresh.generation && last?.targets == first.targets
              && session.platformWrites == before + 3 && session.broker.receipts.first?.status == expected
              && session.broker.totals.admitted == 2 && session.broker.totals.unresolved == 0
              && session.broker.reservations == 0 && session.broker.quarantined == 0,
              "new layout failed or original receipt was rewritten")
}
