import Delegation
import DesktopCore
import OfflineDesktop
import PlatformSimulator
import WindowPlanner

// Every fault crosses the session used by playback and the desktop. A
// successful rescue must permit new work on the exact three original leaves.
func adapterBarriers() throws {
    enum Finish { case now, resume, revoked, ownerChanged, recover, cancelled }
    let cases: [(SimFault, Finish, SimReceipt.Outcome)] = [
        (.ignore, .now, .diverged), (.partial(1), .now, .diverged), (.unobserved, .now, .effectUnknown),
        (.lostAcknowledgement, .now, .verified), (.delay, .resume, .verified),
        (.delay, .revoked, .effectUnknown), (.delay, .ownerChanged, .effectUnknown),
        (.delay, .cancelled, .effectUnknown), (.delay, .recover, .effectUnknown),
    ]
    for (fault, finish, expected) in cases {
        var session = DesktopSession()
        session.send(.run(.allocate))
        let (channel, scope) = try session.requireLease()
        let seed = session.state
        let source = session.platform.fence.source
        try session.agentResize(fault: fault)
        guard let original = session.broker.receipts.first else { throw CheckFailure("no receipt") }
        try check(original.targets == scope.windows && original.targets.count == 3, "sibling changes missing")
        if finish != .now {
            try check(session.state == seed && !session.platform.completeMembership
                      && session.scene.lease.outstanding == 1, "premature commit")
            let before = session.platformWrites
            switch finish {
            case .revoked: session.send(.run(.revoke))
            case .ownerChanged:
                session.send(.run(.select(5)))
                try session.finishAgentLayout()
            case .recover: session.send(.run(.recover))
            case .cancelled: try check(session.cancelHeld(channel: channel, id: original.id), "cancel denied")
            case .resume: try session.finishAgentLayout()
            default: break
            }
            let writes = session.platformWrites
            if finish == .revoked || finish == .cancelled {
                try check(writes == before, "late write")
            }
            try check((try? session.finishAgentLayout()) == nil && session.platformWrites == writes,
                      "duplicate completion accepted")
        }

        let verified = expected == .verified
        if !verified && finish != .recover {
            try check(session.platform.status.quarantined.values.first == expected, "wrong platform outcome")
            try check(session.state.trees[q] == seed.trees[q], "unverified layout promoted")
            try check(session.broker.reservations == 0 && session.scene.lease.quarantined == 3,
                      "zero reservations hid a hold")
            let held = session.broker
            for window in scope.windows {
                let nowhere = LeasePlacement(x: 0, y: 0, width: 1, height: 1, visible: true, floating: false)
                let unrelated = LeaseEvidence.layout(
                    observedAt: Stamp(epoch: source.epoch, sequence: source.sequence + 10), placement: nowhere)
                let stale = LeaseEvidence.layout(observedAt: source, placement: nowhere)
                let reused = LeaseWindow(id: window.id, birth: window.birth + 1, pid: window.pid)
                func reason(_ evidence: LeaseEvidence?, _ id: UInt64, _ target: LeaseWindow,
                            _ action: LeaseAction = .layout) -> LeaseDenial? {
                    held.recoveryBlocker(channel, id: id, action: action, target: target, evidence: evidence)
                }
                try check(reason(nil, original.id, window) == .readbackMissing, "no evidence")
                try check(reason(stale, original.id, window) == .staleRevision, "stale evidence")
                try check(reason(unrelated, original.id, window) == .intentConflict, "wrong frames")
                try check(reason(unrelated, original.id + 1, window) == .wrongTarget, "different issue")
                try check(reason(unrelated, original.id, window, .editModel) == .wrongTarget, "different action")
                try check(reason(unrelated, original.id, reused) == .wrongTarget, "reused identity")
            }
            let writes = session.platformWrites
            session.send(.run(.agentArrange))
            try check(session.platformWrites == writes && session.broker.quarantined == 3,
                      "new edit crossed an unresolved hold")
            let revision = session.state.version.revision
            let cut = session.platform.fence.source
            session.send(.run(.recover))
            try check(session.platform.fence.source.sequence > cut.sequence, "no fresh observation")
            if finish != .revoked {
                try check(session.state.version.revision == revision, "compensation invented a mutation")
            }
        }
        try check(session.broker.receipts.first?.status == (verified ? .verified : .effectUnknown),
                  "late or ambiguous terminal outcome")
        try check(session.readback == session.platform.confirmed && session.platform.completeMembership
                  && session.scene.lease.quarantined == 0 && session.scene.lease.outstanding == 0
                  && session.broker.reservations == 0, "recovery incomplete \(fault) \(finish)")
        if finish == .ownerChanged {
            try check(session.state.selected == SpaceID("owner.5"), "recovery erased owner navigation")
        }
        if finish == .revoked {
            session.send(.run(.allocate))
            let (next, replacement) = try session.requireLease()
            try check(channel.generation != next.generation && scope.windows == replacement.windows
                      && !session.broker.active(channel), "retired grant revived")
        }
        let prior = session.platformWrites
        try session.agentResize(fault: .normal)
        let next = session.broker.receipts.last
        try check(next?.status == .verified && next?.id != original.id && next?.targets == original.targets
                  && session.platformWrites == prior + 3, "new edit blocked on original windows")
        try check(session.broker.receipts.first?.status == (verified ? .verified : .effectUnknown),
                  "historical receipt rewritten")
    }
    for count in [-1, 3, Int.max] {
        var session = DesktopSession()
        session.send(.run(.allocate))
        let writes = session.platformWrites
        try check((try? session.agentResize(fault: .partial(count))) == nil
                  && session.broker.receipts.first?.status == .cancelled
                  && session.platformWrites == writes && session.broker.totals.issued == 0
                  && session.broker.quarantined == 0 && session.broker.reservations == 0,
                  "invalid fault caused an unrecoverable hold")
        try session.agentResize(fault: .normal)
        try check(session.broker.receipts.last?.status == .verified, "bad fault poisoned later work")
    }
    try intentBarrier()
    print("PASS · nine shared-session layout barriers, all siblings, new edits and retired grants")
}

private func intentBarrier() throws {
    var session = DesktopSession()
    session.send(.run(.allocate))
    let (channel, scope) = try session.requireLease()
    var broker = session.broker
    var machine = try DesktopMachine(seed: session.state)
    let first = session.state.trees[q]!.leaves.first!
    let revision = session.state.version.revision
    let forty = try machine.prepare(.resize(first, q, .init(2, 5)), tick: 0)
    let sixty = try machine.prepare(.resize(first, q, .init(3, 5)), tick: 0)
    let targets = try forty.touched(in: scope)
    let original = try forty.intent(in: scope), swapped = try sixty.intent(in: scope)
    guard case .admitted(let id) = broker.offer(
        channel, key: 1, intent: original, targets: targets, revision: revision, deadline: 12)
    else { throw CheckFailure("not admitted") }
    try check(broker.offer(channel, key: 1, intent: swapped, targets: targets, revision: revision, deadline: 12)
              == .denied(.intentConflict), "changed resize replayed")
    let writes = machine.platform.writeCount
    let issued = broker.dispatch(channel, id: id, current: scope, revision: revision, touching: targets,
                                 performing: swapped, observedAt: machine.platform.snapshot.fence.source) {
        _ = try? machine.submit(sixty)
    }
    try check(!issued && machine.platform.writeCount == writes && broker.reservations == 0,
              "swapped plan reached sink")
    try check(broker.offer(channel, key: 1, intent: original, targets: targets, revision: revision, deadline: 12)
              == .duplicate(id) && broker.lookup(channel, id: id)?.reason == .intentConflict,
              "exact retry failed to retrieve rejected dispatch")
}

func modelRecovery() throws {
    for retire in [false, true] {
        var session = DesktopSession()
        session.send(.run(.allocate))
        let (channel, _) = try session.requireLease()
        guard let seed = session.withBroker({ $0.subscribe(channel) }) else { throw CheckFailure("no seed") }
        try session.agentModel(suppressReadback: true)
        if retire { session.send(.run(.revoke)) }
        session.send(.run(.recover))
        let changes = session.withBroker { $0.replay(channel, after: seed.cursor) }
        let projected = session.broker.projection(channel)
        if retire {
            guard case .denied = changes, projected == nil else { throw CheckFailure("published after retirement") }
            session.send(.run(.allocate))
        } else {
            guard case .changes(let history) = changes, history.count == 1,
                  history.first?.projection == projected, projected?.rows.map(\.modelRevision) == [2, 1, 1]
            else { throw CheckFailure("reconciled model absent from stream") }
        }
        try session.agentModel(suppressReadback: false)
        let current = try session.requireLease().0
        try check(session.broker.receipts.map(\.status) == [.effectUnknown, .verified]
                  && session.broker.projection(current)?.rows.map(\.modelRevision) == [3, 1, 1]
                  && session.broker.quarantined == 0, "model recovery blocked fresh edit")
    }
    print("PASS · reconciled model published exactly once to live scope, never to retired stream")
}

func interruptedQueue() throws {
    for action in [DesktopAction.recover, .select(5), .fault] {
        var session = DesktopSession(scenario: .revocation)
        try advance(&session, to: 22)
        try check(session.scene.lease.outstanding == 2, "queued work did not overlap")
        session.send(.run(action))
        try check(session.broker.receipts[2].status == .cancelled && session.broker.receipts[2].issuedAt == nil,
                  "permanently stale queue still holds a reservation")
        if action != .recover { session.send(.run(.recover)) }
        try check(session.scene.lease.outstanding == 0 && session.scene.lease.quarantined == 0,
                  "stale reservation blocked recovered work")
        session.send(.run(.agentArrange))
        try check(session.broker.receipts.last?.status == .verified, "new arrangement failed")
    }

    // A third geometry outside the issued before/after pair is not a
    // compensatable prefix. Do not invent the owner's adoption decision.
    var unresolved = DesktopSession()
    unresolved.send(.run(.allocate))
    try unresolved.agentResize(fault: .resizeOnly)
    unresolved.send(.run(.recover))
    try check(unresolved.scene.lease.quarantined == 3 && unresolved.scene.events.first?.status == .refused
              && unresolved.scene.events.first?.detail.contains("needsAdoption") == true
              && unresolved.broker.receipts.first?.status == .effectUnknown,
              "unrelated third geometry cleared")
    print("PASS · superseded proposals cancelled, unrelated geometry explicitly held")
}
