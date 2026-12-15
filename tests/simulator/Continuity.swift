import DesktopCore
import PlatformSimulator

func stream() throws {
    var sim = try SimExecutor(seed: baseline, retention: 6)
    let first = sim.snapshot
    for n in 1...40 { try execute(&sim, UInt64(n), n % 2 == 0 ? baseline : adjusted) }
    let seed = sim.snapshot
    try require(seed.cursor.sequence == 40 && seed.confirmed == baseline, "S=40")
    let moved = window(1, "owner.11", visibility: .hidden)
    let transfer = scene(moved, left, right)
    try execute(&sim, 41, transfer)
    let s41 = sim.snapshot
    try execute(&sim, 42, baseline)
    try execute(&sim, 43, transfer)
    try execute(&sim, 44, baseline)
    try execute(&sim, 45, transfer)
    guard case .changes(let batch) = sim.updates(after: seed.cursor), batch.count == 5 else {
        throw Mismatch(description: "failed snapshot plus subscription")
    }
    try require(batch[0].edits.count == 1 && batch[0].edits[0].before == owner, "atomic source")
    try require(batch[0].edits[0].after == moved && batch[0].status.fence.cursor == s41.cursor, "atomic send")
    try require(seed.confirmed == baseline, "encoder seed mutated")
    var client = SimReplica(seed: seed)
    client.receive(.changes([batch[0], batch[0]]))
    try require(!client.needsSeed && client.snapshot == s41, "duplicate change")
    client.receive(.changes([batch[2]]))
    client.receive(.changes([batch[1]]))
    try require(client.needsSeed && client.snapshot == s41, "filled hole without reseed")
    try require(sim.updates(after: first.cursor) == .gap, "slow consumer overrun")
    for bad in [
        SimCursor(origin: seed.cursor.origin, session: login, epoch: 1, sequence: .max),
        SimCursor(origin: seed.cursor.origin, session: SessionID("other"), epoch: 1, sequence: 44),
        SimCursor(origin: seed.cursor.origin, session: login, context: 2, epoch: 1, sequence: 44),
        SimCursor(origin: seed.cursor.origin, session: login, epoch: 2, sequence: 44),
    ] {
        try require(sim.updates(after: bad) == .gap, "wrong cursor returned data")
    }
    client = SimReplica(seed: sim.snapshot)
    let s45 = client.snapshot
    let obsolete = try sim.prepare(operation: 46, desired: baseline)
    sim.injectSourceGap()
    client.receive(sim.updates(after: s45.cursor))
    try require(client.snapshot == sim.snapshot && !client.needsSeed, "lost valid delivery")
    try require(client.snapshot.cursor.sequence == 46 && !client.snapshot.completeMembership, "source gap")
    try require(client.snapshot.fence.source.sequence == s45.fence.source.sequence + 2, "source watermark")
    try require(sim.issue(obsolete).reason == .stalePlan && sim.readback == transfer, "issued across gap")
    try rejects(.sourceGap) { try sim.prepare(operation: 46, desired: baseline) }
    try rejects(.needsAdoption) { try sim.reseed(baseline) }
    try sim.reseed(transfer)
    client.receive(sim.updates(after: client.snapshot.cursor))
    try require(client.snapshot.completeMembership && client.snapshot == sim.snapshot, "source reseed")
    try rejects(.stalePlan) { try sim.prepare(operation: 46, desired: baseline, against: s45.fence) }
    try execute(&sim, 46, baseline)
    try require(sim.snapshot.confirmed == baseline && sim.readback == baseline, "post-gap execution")
    print("PASS · atomic 40→41 send, missing 42, reseed 45, independent source gap 46 and recovery")
}

func bounds() throws {
    let rows = (1...8_193).map { window(UInt64($0), visibility: .hidden) }
    let large = SimScene(displays: [primary], windows: rows)
    let blank = SimScene(displays: [primary], windows: [])
    var sim = try SimExecutor(seed: blank)
    let before = sim.snapshot
    try execute(&sim, 1, large)
    try require(sim.updates(after: before.cursor) == .gap && sim.readback == large, "unbounded replay")
    let after = sim.snapshot
    try execute(&sim, 2, SimScene(displays: [primary], windows: Array(rows.dropLast())))
    var view = SimReplica(seed: after)
    view.receive(sim.updates(after: after.cursor))
    try require(!view.needsSeed && view.snapshot == sim.snapshot, "stream did not resume")
    let tooMany = SimScene(displays: [primary], windows: rows + rows)
    try rejects(.capacity) { try sim.prepare(operation: 3, desired: tooMany) }

    // A legal end state can still have an oversized partial prefix. Reserve
    // room for the injected partial result before delivering the first edit.
    let full = (2...16_385).map { window(UInt64($0), visibility: .hidden) }
    sim = try SimExecutor(seed: SimScene(displays: [primary], windows: full))
    let newcomer = window(1, visibility: .hidden, generation: 16_386)
    let desired = SimScene(displays: [primary], windows: [newcomer] + Array(full.dropLast()))
    let refusal = try execute(&sim, 1, desired, .partial(1), expecting: .refused)
    try require(refusal.reason == .capacity && sim.writeCount == 0, "partial quota")

    let many = (1...33).map { window(UInt64($0), "test.\($0)", visibility: .hidden) }
    let start = SimScene(displays: [primary], windows: many)
    sim = try SimExecutor(seed: start)
    for i in 0..<32 {
        var candidate = many
        candidate[i] = window(UInt64(i + 1), "test.\(i + 1)", x: 25, visibility: .hidden)
        let desired = SimScene(displays: [primary], windows: candidate)
        try execute(&sim, UInt64(i + 1), desired, .delay, expecting: .pending)
    }
    try rejects(.capacity) { try sim.prepare(operation: 33, desired: start) }
    try rejects(.busy) { try sim.recover() }
    sim.crash()
    try require(sim.snapshot.status.quarantined.count == 32, "missing interruption outcomes")
    try require(sim.snapshot.status.quarantined.values.allSatisfy { $0 == .effectUnknown }, "false cancellation")
    try sim.quiesce(against: sim.snapshot.fence, stopped: true)
    try sim.recover()
    try require(sim.writeCount == 0 && sim.snapshot.status.pending.isEmpty, "pending after rescue")
    try require(sim.snapshot.completeMembership && sim.snapshot.confirmed == start, "recovery coverage")
    print("PASS · bounded retention, 8,193-edit gap, 32 held issues and clean crash rescue")
}

func lifetimes() throws {
    var sim = try SimExecutor(seed: scene(owner))
    let prior = try sim.prepare(operation: 1, desired: scene(window(1, x: 4)))
    try rejects(.invalidLifetime) { try sim.prepare(operation: 1, desired: scene(window(1, birth: 5))) }
    let newProcess = scene(window(1, generation: 2, birth: 5))
    try sim.externalChange(to: newProcess)
    try require(sim.issue(prior).reason == .stalePlan && sim.readback == newProcess, "PID reuse")
    try require(sim.snapshot.confirmed == scene(owner), "replacement auto-adopted")
    try sim.reseed(newProcess)
    let delayed = try execute(&sim, 1, scene(window(1, x: 10, generation: 2, birth: 5)), .delay, expecting: .pending)
    let replacement = scene(window(1, generation: 3, birth: 5))
    try sim.externalChange(to: replacement)
    try require(sim.settle(delayed).reason == .lateResult && sim.readback == replacement, "alias reuse")
    try sim.reseed(replacement)
    try execute(&sim, 2, scene())
    try rejects(.invalidLifetime) { try sim.prepare(operation: 3, desired: replacement) }
    try execute(&sim, 3, scene(window(1, generation: 4, birth: 5)))
    try require(sim.snapshot.completeMembership && sim.readback == sim.snapshot.confirmed, "new incarnation")

    // The unobserved addition and the owner sibling share one process.
    // Exercise both insertion-before-removal and removal-before-insertion.
    for alias: UInt64 in [1, 10] {
        let prior = window(9, generation: 1)
        let next = scene(window(alias, generation: 3, birth: 5))
        sim = try SimExecutor(seed: scene(prior))
        try rejects(.invalidLifetime) { try sim.prepare(operation: 1, desired: next) }
        try execute(&sim, 1, scene(prior, left), .unobserved, expecting: .effectUnknown)
        try rejects(.invalidLifetime) { try sim.prepare(operation: 2, desired: next) }
        try require(sim.readback == scene(prior, left) && sim.writeCount == 1, "mixed process lifetimes")
        try sim.externalChange(to: next)
        try sim.reseed(next)
        try require(sim.snapshot.confirmed == next && sim.snapshot.completeMembership, "observed PID reuse")
    }

    sim = try SimExecutor(seed: baseline)
    let old = try sim.prepare(operation: 1, desired: adjusted)
    let paused = window(2, "agent.Q", screen: nil, x: -1200, visibility: .suspended)
    let paused2 = window(3, "agent.Q", screen: nil, x: -600, visibility: .suspended)
    let lost = SimScene(displays: [primary], windows: [owner, paused, paused2])
    try execute(&sim, 1, lost)
    try require(sim.issue(old).reason == .stalePlan && sim.snapshot.fence.topology == 2, "lost display")
    try rejects(.invalidLifetime) { try sim.prepare(operation: 2, desired: baseline) }
    let replugged = SimScene(displays: [primary, panel(2, 3)], windows: lost.windows)
    try execute(&sim, 2, replugged)
    try require(sim.readback == replugged && sim.snapshot.fence.topology == 3, "grant revived")
    let renumbered = SimScene(displays: [primary, panel(4, 3)], windows: lost.windows)
    try execute(&sim, 3, renumbered)
    try require(sim.snapshot.confirmed == renumbered, "renumbering")
    print("PASS · PID and birth, same-process alias reuse, closure, display loss and recycling")
}

func coldReset() throws {
    var first = try SimExecutor(seed: baseline)
    var second = try SimExecutor(seed: baseline)
    let old = try first.prepare(operation: 1, desired: adjusted)
    let ticket = first.issue(old, fault: .delay)
    let before = second.snapshot
    try require(second.issue(old).reason == .stalePlan && second.snapshot == before, "replayed command")
    try rejects(.changedWriter) { try second.quiesce(against: old.fence, stopped: true) }
    let other = scene(window(1, x: 50), left, right)
    let pending = try execute(&second, 1, other, .delay, expecting: .pending)
    try require(second.settle(ticket).reason == .lateResult && second.abandon(ticket).reason == .lateResult,
                "foreign operation matched")
    try require(second.writeCount == 0 && second.snapshot.status.pending == [1], "replayed result")
    try require(first.settle(ticket).outcome == .verified && second.settle(pending).outcome == .verified,
                "did not settle valid issues")
    let a = first.snapshot, b = second.snapshot
    try require(a.cursor.sequence == b.cursor.sequence && a.confirmed != b.confirmed, "invalid fixture")
    var replica = SimReplica(seed: a)
    replica.receive(second.updates(after: a.cursor))
    try require(replica.needsSeed && replica.snapshot == a, "equal-numbered foreign cursor")
    var mixed = SimReplica(seed: first.snapshot)
    mixed.receive(second.updates(after: before.cursor))
    try require(mixed.needsSeed && mixed.snapshot == a, "foreign changes applied")
    let parked = scene(window(1, "internal.park", mode: .parked, visibility: .hidden))
    try rejects(.needsAdoption) { try SimExecutor(seed: parked, writer: .reference) }
    print("PASS · cold reset rejects old commands, late callbacks, writer and cursor reuse")
}
