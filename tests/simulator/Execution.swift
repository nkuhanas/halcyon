import DesktopCore
import PlatformSimulator

func validation() throws {
    try rejects(.invalidScene) { try SimExecutor(seed: SimScene(displays: [], windows: [])) }
    try rejects(.wrongContext) {
        try SimExecutor(seed: SimScene(displays: [primary, panel(7, 2, epoch: 2)], windows: []))
    }
    try rejects(.wrongContext) { try SimExecutor(seed: scene(window(1, session: SessionID("another")))) }
    try rejects(.invalidLifetime) { try SimExecutor(seed: scene(window(0, generation: 2))) }
    try rejects(.invalidLifetime) { try SimExecutor(seed: SimScene(displays: [panel(0, 1)], windows: [])) }
    try rejects(.invalidLifetime) {
        try SimExecutor(seed: SimScene(displays: [primary, panel(1, 2)], windows: []))
    }
    try rejects(.invalidLifetime) { try SimExecutor(seed: scene(owner, owner)) }
    try rejects(.invalidLifetime) { try SimExecutor(seed: scene(owner, window(4, generation: 1))) }
    try rejects(.invalidLifetime) { try SimExecutor(seed: scene(owner, window(4, birth: 5))) }
    try rejects(.invalidLifetime) { try SimExecutor(seed: scene(window(4, screen: panel(2, 3)))) }
    try rejects(.invalidFrame) { try SimExecutor(seed: scene(window(1, width: 0))) }
    try rejects(.invalidFrame) { try SimExecutor(seed: scene(window(1, x: Int.max))) }
    try rejects(.conflictingVisibility) { try SimExecutor(seed: scene(owner, window(4, "owner.10"))) }
    try rejects(.conflictingVisibility) { try SimExecutor(seed: scene(owner, window(4, screen: external))) }
    try rejects(.conflictingVisibility) { try SimExecutor(seed: scene(window(1, visibility: .suspended))) }
    try rejects(.conflictingVisibility) { try SimExecutor(seed: scene(window(1, mode: .parked))) }
    try rejects(.capacity) { try SimExecutor(seed: baseline, retention: 0) }
    let reversed = SimScene(displays: [external, primary], windows: [right, owner, left])
    try require(reversed == baseline, "storage order changed seed")
    print("PASS · identity, evidence, overflow and conflicting visibility rejections")
}

func readback() throws {
    var sim = try SimExecutor(seed: baseline)
    let bad = try sim.prepare(operation: 1, desired: adjusted)
    let receipt = sim.issue(bad, fault: .partial(3))
    try require(!receipt.issued && receipt.reason == .badFault && sim.writeCount == 0, "bad fault mutated")
    let ignored = try execute(&sim, 1, adjusted, .ignore, expecting: .diverged)
    try require(ignored.acknowledged && sim.readback == baseline, "ignored with false success")
    try require(sim.snapshot.confirmed == baseline && !sim.snapshot.completeMembership, "ignored covered")
    try rejects(.busy) { try sim.prepare(operation: 2, desired: adjusted) }
    try sim.recover()
    let released = sim.snapshot
    try require(sim.issue(bad).reason == .changedWriter && sim.snapshot == released, "replayed old writer")

    let partial = try execute(&sim, 2, adjusted, .partial(1), expecting: .diverged)
    try require(partial.issued && sim.readback == scene(owner, wide, right), "prefix not applied")
    try require(sim.snapshot.confirmed == baseline, "partial committed")
    try require(sim.snapshot.status.quarantined[2] == .diverged, "lost mismatch")
    try require(sim.snapshot.uncertainSpaces == [SpaceID("agent.Q")], "scope of uncertainty")
    try require(!sim.confirms(sim.snapshot, covering: [SpaceID("agent.Q")]), "quarantine became evidence")
    try require(!sim.confirms(released, covering: [owner.space]), "stale snapshot became evidence")
    try require(sim.confirms(sim.snapshot, covering: [owner.space, SpaceID("owner.1")]),
                "disjoint verified or empty workspace blocked")
    try require(!sim.confirms(sim.snapshot, covering: []), "unscoped readback")
    try sim.recover()
    try require(sim.readback == baseline && sim.snapshot.completeMembership, "partial compensation")
    let noAck = try execute(&sim, 3, adjusted, .lostAcknowledgement)
    try require(!noAck.acknowledged && sim.snapshot.confirmed == adjusted, "verified requires readback")
    try rejects(.staleOperation) { try sim.prepare(operation: 3, desired: baseline) }

    let missing = try execute(&sim, 4, baseline, .unobserved, expecting: .effectUnknown)
    try require(!missing.acknowledged && sim.readback == baseline, "unobservable fault")
    try require(sim.snapshot.confirmed == adjusted && !sim.snapshot.completeMembership, "invented evidence")
    try require(sim.settle(missing).reason == .lateResult, "blind retry")
    try sim.recover()
    try require(sim.readback == adjusted, "lost acknowledgement rescue")

    let old = scene(window(1, x: 50, width: 800), wide, narrow)
    try execute(&sim, 5, old, .resizeOnly, expecting: .diverged)
    let intermediate = scene(window(1, width: 800), wide, narrow)
    try require(sim.readback == intermediate && sim.snapshot.confirmed == adjusted, "partial frame")
    let writes = sim.writeCount
    try rejects(.needsAdoption) { try sim.recover() }
    try require(sim.snapshot.fence.writer == .none && sim.writeCount == writes, "overwrote changed bounds")
    try rejects(.needsAdoption) { try sim.reseed(old) }
    try sim.reseed(intermediate)
    try sim.acquire(.halcyon, against: sim.snapshot.fence)
    try require(sim.snapshot.confirmed == intermediate && sim.snapshot.completeMembership, "adoption")
    print("PASS · ignored ack, prefix, dropped ack, unknown, partial frame and independent readback")
}

func isolation() throws {
    let changedOwner = window(1, x: 100)
    let ownerOnly = scene(changedOwner, left, right)
    var sim = try SimExecutor(seed: baseline)
    let held = try execute(&sim, 1, adjusted, .delay, expecting: .pending)
    try require(held.issued && !held.acknowledged && sim.readback == baseline, "pending semantics")
    try require(sim.snapshot.status.pending == [1] && !sim.snapshot.completeMembership, "pending state")
    try rejects(.busy) { try sim.prepare(operation: 2, desired: scene(owner, left)) }
    try rejects(.busy) {
        try sim.prepare(operation: 2, desired: SimScene(displays: [primary], windows: [owner]))
    }
    try execute(&sim, 2, ownerOnly)
    try require(sim.readback == ownerOnly && sim.snapshot.status.pending == [1], "owner progress")
    let final = sim.settle(held)
    let combined = scene(changedOwner, wide, narrow)
    try require(final.outcome == .verified && sim.snapshot.completeMembership, "delayed issue")
    try require(sim.readback == combined && sim.snapshot.confirmed == combined, "stale owner overwrite")
    let writes = sim.writeCount
    try require(sim.settle(held).reason == .lateResult && sim.writeCount == writes, "double settle")

    let lost = try execute(&sim, 3, ownerOnly, .delay, expecting: .pending)
    try require(sim.abandon(lost).outcome == .effectUnknown, "lost issue labelled cancelled")
    try require(sim.settle(lost).reason == .lateResult && sim.writeCount == writes, "stale issue")
    try execute(&sim, 4, adjusted)
    try sim.recover()
    try require(sim.readback == adjusted && sim.snapshot.completeMembership, "uncertain blocked owner")

    try execute(&sim, 5, baseline, .unobserved, expecting: .effectUnknown)
    try execute(&sim, 6, combined)
    try require(sim.readback == ownerOnly && sim.snapshot.confirmed == combined, "cross-scope readback")
    try require(sim.snapshot.status.quarantined == [5: .effectUnknown], "uncertainty hidden by owner work")
    try sim.recover()
    try require(sim.readback == combined && sim.snapshot.completeMembership, "restore changed owner")

    let fencedIssue = try execute(&sim, 7, ownerOnly, .delay, expecting: .pending)
    let unissued = try sim.prepare(operation: 8, desired: adjusted)
    sim.invalidatePolicy()
    let fenced = sim.snapshot
    try require(sim.issue(unissued).reason == .stalePlan, "stale policy issued")
    try require(sim.settle(fencedIssue).reason == .lateResult && sim.snapshot == fenced, "late result")
    try sim.recover()
    try require(sim.readback == combined, "revoked delayed request took effect")

    // An owner selecting the same slot has no geometry diff. Require an
    // explicit footprint that covers both ends of every actual edit.
    sim = try SimExecutor(seed: baseline)
    let ownerScope: Set<SpaceID> = [SpaceID("owner.9")]
    try rejects(.invalidScene) { try sim.prepare(operation: 1, desired: adjusted, covering: ownerScope) }
    let navigation = try execute(&sim, 1, adjusted, .delay, expecting: .pending)
    try rejects(.busy) { try sim.prepare(operation: 2, desired: baseline) }
    try rejects(.busy) { try sim.prepare(operation: 2, desired: baseline, covering: [SpaceID("agent.Q")]) }
    let repeated = try sim.prepare(operation: 2, desired: baseline, covering: ownerScope)
    try require(sim.issue(repeated).outcome == .verified && sim.writeCount == 0, "logical owner navigation")
    try require(sim.settle(navigation).outcome == .verified, "disjoint logical navigation")

    // With no visible workspace yet, two grants could otherwise each put
    // their first window on the same apparently free screen.
    sim = try SimExecutor(seed: scene())
    try execute(&sim, 1, scene(left), .unobserved, expecting: .effectUnknown)
    let intruder = window(3, "agent.B", screen: external)
    try rejects(.busy) { try sim.prepare(operation: 2, desired: scene(intruder)) }
    try rejects(.busy) { try sim.prepare(operation: 2, desired: scene(window(3, birth: 99))) }
    try require(sim.writeCount == 1 && sim.readback == scene(left), "cross-scope issue")
    try rejects(.needsAdoption) { try sim.recover() }
    try require(sim.readback == scene(left), "unknown creation closed automatically")
    print("PASS · disjoint owner work during delay or missing feedback, late results and policy fencing")
}
