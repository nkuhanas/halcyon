import DesktopCore
import PlatformSimulator

func handoff() throws {
    var sim = try SimExecutor(seed: baseline, writer: .reference)
    let initial = sim.snapshot.fence
    try rejects(.changedWriter) { try sim.prepare(operation: 1, desired: adjusted) }
    try rejects(.writerActive) { try sim.acquire(.halcyon, generation: initial.writerGeneration) }
    try rejects(.writerUnconfirmed) {
        try sim.quiesce(generation: initial.writerGeneration, stopped: false)
    }
    try rejects(.writerUnconfirmed) { try sim.recover() }
    try rejects(.changedWriter) { try sim.quiesce(generation: initial.writerGeneration, stopped: true) }
    try require(sim.snapshot.fence.writer == .blocked && sim.writeCount == 0, "unsafe takeover")
    try sim.quiesce(generation: sim.snapshot.fence.writerGeneration, stopped: true)
    try require(sim.snapshot.fence.writer == .none, "writer not fenced")
    try rejects(.changedWriter) { try sim.acquire(.halcyon, generation: initial.writerGeneration) }
    try sim.acquire(.halcyon, generation: sim.snapshot.fence.writerGeneration)
    let blocked = try sim.prepare(operation: 1, desired: adjusted)
    sim.competingWriter()
    try require(sim.issue(blocked).reason == .changedWriter && sim.writeCount == 0, "competing writer")
    try sim.quiesce(generation: sim.snapshot.fence.writerGeneration, stopped: true)
    try sim.recover()
    try require(sim.issue(blocked).reason == .changedWriter, "old writer after takeover")
    try execute(&sim, 1, adjusted)
    let parked = window(1, "internal.park", mode: .parked, visibility: .hidden)
    let parkedScene = scene(parked, wide, narrow)
    try execute(&sim, 2, parkedScene)
    let prior = sim.snapshot
    sim.crash()
    try require(sim.updates(after: prior.cursor) == .gap, "cursor survived restart")
    try rejects(.writerUnconfirmed) { try sim.recover(to: .reference) }
    try sim.quiesce(generation: sim.snapshot.fence.writerGeneration, stopped: true)
    try rejects(.needsAdoption) { try sim.acquire(.reference, generation: sim.snapshot.fence.writerGeneration) }
    let seed = sim.snapshot
    try sim.recover(to: .reference)
    try require(sim.readback == adjusted && sim.snapshot.confirmed == adjusted, "park recovery changed sibling")
    guard case .changes(let records) = sim.updates(after: seed.cursor) else {
        throw Mismatch(description: "missing recovery proof")
    }
    let writers = records.map { $0.status.fence.writer }
    try require(writers == [.rescue, .rescue, .none, .reference], "writer overlap \(writers)")
    try require(records[1].edits.count == 1 && records[1].edits[0].before == parked, "undo journal")
    try rejects(.changedWriter) { try sim.prepare(operation: 3, desired: adjusted) }

    sim = try SimExecutor(seed: adjusted)
    try execute(&sim, 1, parkedScene, .unobserved, expecting: .effectUnknown)
    sim.crash()
    try sim.quiesce(generation: sim.snapshot.fence.writerGeneration, stopped: true)
    try sim.recover(to: .reference)
    try require(sim.readback == adjusted, "crash during unconfirmed park")

    sim = try SimExecutor(seed: adjusted)
    try execute(&sim, 1, parkedScene)
    let manuallyMoved = scene(window(1, "internal.park", x: 12, mode: .parked, visibility: .hidden), wide, narrow)
    try sim.externalChange(to: manuallyMoved)
    let count = sim.writeCount
    try rejects(.needsAdoption) { try sim.recover(to: .reference) }
    try sim.reseed(manuallyMoved)
    try rejects(.needsAdoption) { try sim.recover(to: .reference) }
    try require(sim.readback == manuallyMoved && sim.writeCount == count, "undo touched manual edit")
    try require(sim.snapshot.fence.writer == .none, "unrecoverable did not hold")

    sim = try SimExecutor(seed: baseline)
    let remaining = scene(owner, right)
    try execute(&sim, 1, remaining, .unobserved, expecting: .effectUnknown)
    try rejects(.needsAdoption) { try sim.recover() }
    try require(sim.readback == remaining && sim.snapshot.confirmed == baseline, "resurrected closed window")
    try sim.reseed(remaining)
    try sim.recover()
    try require(sim.snapshot.completeMembership && sim.snapshot.confirmed == remaining, "manual reseed")
    print("PASS · single writer, stale lock, interference, crash, parking undo, rollback and manual holds")
}

// Compare the observed platform and a separate replay consumer after each
// barrier. The expected projection is advanced only by the test oracle.
func replay() throws {
    var sim = try SimExecutor(seed: baseline, retention: 8)
    var replica = SimReplica(seed: sim.snapshot)
    var expected = baseline
    for operation in UInt64(1)...512 {
        let target = expected == baseline ? adjusted : baseline
        let stale = try sim.prepare(operation: operation, desired: target)
        switch operation % 8 {
        case 0: try execute(&sim, operation, target, .ignore, expecting: .diverged)
        case 1: try execute(&sim, operation, target, .partial(1), expecting: .diverged)
        case 2: try execute(&sim, operation, target, .unobserved, expecting: .effectUnknown)
        case 3, 4:
            try execute(&sim, operation, target, .delay, expecting: .pending)
            if operation % 8 == 3 {
                try require(sim.abandon(operation: operation).outcome == .effectUnknown, "missing terminal")
            } else {
                try require(sim.settle(operation: operation).outcome == .verified, "bad delayed verification")
                expected = target
            }
        default:
            try execute(&sim, operation, target, operation % 8 == 5 ? .lostAcknowledgement : .normal)
            expected = target
        }
        let current = sim.snapshot
        try require(!sim.issue(stale).issued && sim.snapshot == current, "stale proposal \(operation)")
        try require(current.confirmed == expected, "unverified commit \(operation)")
        replica.receive(sim.updates(after: replica.snapshot.cursor))
        try require(replica.snapshot == current && !replica.needsSeed, "first barrier \(operation)")
        if !current.completeMembership { try sim.recover() }
        replica.receive(sim.updates(after: replica.snapshot.cursor))
        try require(replica.snapshot == sim.snapshot && !replica.needsSeed, "second barrier \(operation)")
        try require(sim.readback == expected && sim.snapshot.completeMembership, "divergence \(operation)")
    }
    print("PASS · 512 mixed terminal operations, stale reissues rejected and two consumer barriers per step")
}
