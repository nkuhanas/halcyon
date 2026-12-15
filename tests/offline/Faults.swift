import Delegation
import DesktopCore
import OfflineDesktop
import PlatformSimulator
import WindowPlanner

// Insert barriers at the adapter boundary. The same complete planner edit
// and lease scope as the preview must survive each readback failure mode.
func adapterBarriers() throws {
    enum Finish { case now, resume, revoked, ownerChanged, recover }
    let cases: [(SimFault, Finish, SimReceipt.Outcome)] = [
        (.ignore, .now, .diverged), (.partial(1), .now, .diverged), (.unobserved, .now, .effectUnknown),
        (.lostAcknowledgement, .now, .verified), (.delay, .resume, .verified),
        (.delay, .revoked, .effectUnknown), (.delay, .ownerChanged, .effectUnknown),
        (.delay, .recover, .effectUnknown),
    ]
    for (fault, finish, expected) in cases {
        var session = DesktopSession()
        session.send(.run(.allocate))
        let (channel, scope) = try session.requireLease()
        var broker = session.broker
        let seed = session.state
        var machine = try DesktopMachine(seed: seed)
        guard let first = seed.trees[q]?.leaves.first else { throw CheckFailure("no agent leaf") }
        let proposal = try machine.prepare(.resize(first, q, .init(3, 5)), tick: 0)
        let targets = try proposal.touched(in: scope)
        try check(targets.count == 3, "sibling changes missing from delegation")
        let rev = seed.version.revision
        guard case .admitted(let id) = broker.offer(
            channel, key: 1, action: .layout, targets: targets, revision: rev)
        else { throw CheckFailure("plan not admitted") }
        var issued: SimReceipt?
        try check(broker.dispatch(channel, id: id, current: scope, revision: rev, touching: targets,
                                  performing: .layout) {
            issued = try? machine.submit(proposal, fault: fault)
        }, "dispatch failed")
        guard var outcome = issued else { throw CheckFailure("unissued request") }
        if outcome.outcome == .pending {
            try check(machine.state == seed && !machine.platform.snapshot.completeMembership, "premature commit")
            if finish == .revoked { broker.revoke(channel) }
            if finish == .ownerChanged {
                let owner = try machine.prepare(.navigate(SpaceID("owner.5")), tick: 1)
                try check(try machine.submit(owner).outcome == .verified, "unrelated owner navigation blocked")
            }
            let before = machine.platform.writeCount
            let ticket = outcome
            if finish == .recover {
                try machine.recover()
                broker.markUnknown(channel, id: id)
            } else {
                let current = broker.revalidate(channel, current: scope)
                    && broker.lookup(channel, id: id)?.status == .issued
                outcome = try machine.finish(ticket, authorized: current)
            }
            try check((try? machine.finish(ticket, authorized: true)) == nil, "duplicate completion accepted")
            if finish != .resume {
                try check(machine.platform.writeCount == before, "late write")
            }
        }
        if finish != .recover {
            try check(outcome.outcome == expected, "wrong adapter outcome for \(fault)")
            if outcome.acknowledged { broker.acknowledge(channel, id: id) }
            if expected == .verified {
                try check(machine.state == proposal.plan.next, "confirmed plan lost")
                try check(broker.verify(channel, id: id, current: scope,
                                        observedRevision: machine.state.version.revision), "receipt verification")
            } else {
                broker.markUnknown(channel, id: id)
                try check(machine.state.trees[q] == seed.trees[q], "unverified layout promoted")
                try machine.recover()
            }
        }
        try check(broker.receipts.first?.status == (expected == .verified ? .verified : .effectUnknown),
                  "late or ambiguous terminal outcome")
        try check(machine.platform.readback == machine.platform.snapshot.confirmed &&
                  machine.platform.snapshot.completeMembership && broker.reservations == 0, "adapter cleanup")
        if finish == .ownerChanged {
            try check(machine.state.selected == SpaceID("owner.5"), "recovery erased foreground navigation")
        }
    }
    print("PASS · eight delegated planner barriers including held, revoked, superseded and lost effects")
}
