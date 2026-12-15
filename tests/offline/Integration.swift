import DesktopCore
import WindowPlanner
import OfflineDesktop
import PlatformSimulator
import Delegation

struct CheckFailure: Error, CustomStringConvertible {
    let description: String
    init(_ text: String) { description = text }
}

func check(_ ok: @autoclosure () throws -> Bool, _ label: String,
           file: StaticString = #fileID, line: Int = #line) throws {
    if try !ok() { throw CheckFailure("\(file):\(line) · \(label)") }
}

let nine = SpaceID("owner.9")
let fourteen = SpaceID("owner.14")
let q = SpaceID("agent.Q")

func advance(_ session: inout DesktopSession, to tick: Int) throws {
    try check(tick >= session.tick && tick <= DesktopSession.duration, "invalid step")
    for _ in session.tick..<tick { session.send(.next) }
    try check(session.tick == tick && session.taskProgress == tick,
              "lost elapsed turn at \(tick)")
}

func verifyScenario(_ scenario: Scenario, trace: Bool = false) throws {
    var demo = DesktopSession(scenario: scenario)
    var owner = DesktopSession()
    let initial = demo.scene
    try check(initial.lease.generation == 7 && initial.lease.active, "A7 not enrolled")
    try check(initial.displays[1].tree == "H 1/2 (#12, V 1/2 (#11, #13))", "initial tree")
    let initialDisplay = initial.displays[1]
    var witness = Set<String>()
    var writes = demo.platformWrites
    for tick in 1...120 {
        owner.send(.next)
        owner.send(.ownerInput)
        demo.send(.next)
        let scene = demo.scene
        let control = owner.scene
        try check(scene.inputs == control.inputs && scene.inputs.attempted == tick && demo.ownerTicks == tick
                  && demo.taskProgress == tick, "skipped owner tick \(tick)")
        try check(scene.displays.first?.windows.first?.inputs == tick, "editor missed a synthetic input")
        try check(scene.selectedWindow == control.selectedWindow && scene.selectedSlot == 9
                    && scene.displays.first == control.displays.first && demo.state.trees[nine] == owner.state.trees[nine],
                  "primary interference \(tick)")
        try check(demo.platform.completeMembership && demo.readback == demo.platform.confirmed, "diverged \(tick)")
        try check(scene.events.count <= 64 && scene.metrics.count == 11, "unbounded or missing view")
        let active = tick < (scenario == .success ? 90 : 26)
        try check(active == scene.lease.active && active == (scene.lease.widget != nil), "widget lifetime \(tick)")
        if tick == 1 || tick == 4 || tick == 5 { witness.insert(scene.lease.widget ?? "") }
        if active, tick >= 5 {
            let share = scenario == .success && tick >= 22 ? "3/5" : "1/2"
            try check(scene.displays[1].tree == "H 1/2 (#11, V \(share) (#12, #13))", "agent tree \(tick)")
            let qWindows = demo.readback.windows.filter { $0.space == q && $0.visibility == .visible }
            try check(qWindows.count == 3 && qWindows.first?.id.id.generation == 11
                        && qWindows.first?.frame == SimFrame(x: -1588, y: 46, width: 782, height: 942),
                      "agent target geometry")
        }
        if !active {
            try check(demo.state.allocations.isEmpty && demo.broker.reservations == 0, "orphaned lease")
            try check(demo.readback.windows.filter { $0.space == q }.allSatisfy {
                $0.visibility == .suspended && $0.display == nil && $0.frame == nil
            }, "agent spilled onto owner")
        }
        if scenario == .revocation {
            switch tick {
            case 12: try check(scene.events.first?.status == .refused, "foreground not denied")
            case 15: try check(demo.broker.receipts.map(\.status) == [.verified, .issued], "missing model issue")
            case 22:
                try check(demo.broker.receipts.map(\.status) == [.verified, .issued, .queued], "no queued resize")
                writes = demo.platformWrites
            case 23...25: try check(demo.platformWrites == writes, "queued resize dispatched early")
            case 26:
                try check(demo.broker.receipts.map(\.status) == [.verified, .effectUnknown, .cancelled],
                          "incorrect terminal knowledge")
                try check(demo.broker.receipts.last?.issuedAt == nil && demo.broker.quarantined == 1, "stale dispatch")
                writes = demo.platformWrites
            case 27...39:
                try check(writes == demo.platformWrites, "late callback issued an effect")
                if tick == 28 { try check(scene.events.first?.title == "Late callback fenced", "no late attempt") }
            case 40: try check(scene.displays.count == 1, "unplug")
            case 54:
                try check(scene.displays.count == 2 && scene.displays[1].number == initialDisplay.number
                            && scene.displays[1].generation > initialDisplay.generation && !scene.displays[1].agent,
                          "recycled identity granted authority")
            case 61: try check(demo.broker.quarantined == 0, "no owner reconciliation")
            default: break
            }
        }
        if trace && [1, 5, 12, 15, 22, 26, 28, 40, 54, 61, 90, 120].contains(tick) {
            let panel = scene.displays.last
            let tree = scene.displays.count > 1 ? "g\(panel!.generation) \(panel!.tree)" : "detached"
            let receipts = demo.broker.receipts.map { $0.status.rawValue }.joined(separator: ",")
            let events = scene.events.filter { $0.tick == tick }.map(\.title).joined(separator: ", ")
            print("t\(tick) editor=\(scene.inputs.delivered)/\(scene.inputs.attempted) held=\(scene.lease.quarantined) pending=\(scene.lease.outstanding) secondary=\(tree) [\(receipts)] widget=\(scene.lease.widget ?? "off") \(events)")
        }
    }
    let totals = demo.broker.totals
    try check(witness.count >= 2 && demo.broker.activeCount == 0 && totals.unresolved == 0, "lease cleanup")
    try check(demo.broker.queuedBytes == 0 && demo.broker.pendingFrames == 0, "frame leak")
    if scenario == .revocation {
        try check([totals.offered,totals.denied,totals.admitted,totals.issued,totals.verified,totals.unknown,totals.cancelled]
                    == [5,2,3,2,1,1,1], "integrated accounting")
    } else {
        try check(totals.verified == 3 && totals.issued == 3 && totals.unknown == 0 && totals.denied == 0
                    && demo.broker.receipts.allSatisfy(\.delivered),
                  "uninterrupted run")
    }
    let final = demo.scene
    demo.send(.replay)
    for _ in 1...120 { demo.send(.tick) }
    try check(demo.scene == final && demo.paused, "nondeterministic playback")
    demo.send(.run(.allocate))
    demo.send(.run(.agentArrange))
    demo.send(.next)
    try check(demo.scene.length == 220 && demo.tick == 121 && demo.activeLease
              && demo.inputs == final.inputs && demo.broker.receipts.last?.status == .verified
              && demo.broker.receipts.last?.generation != 7, "manual work after completed replay")
    for _ in 121..<220 { demo.send(.next) }
    try check(!demo.activeLease && demo.broker.quarantined == 0 && demo.scene.lease.outstanding == 0,
              "extended enrollment never expired")
}

func failures() throws {
    for (scenario, boundary) in [(Scenario.revocation, 26), (.success, 90), (.sandbox, 100)] {
        var sim = DesktopSession(scenario: scenario)
        if scenario == .sandbox { sim.send(.run(.allocate)) }
        try advance(&sim, to: boundary - 1)
        let confirmed = sim.platform.confirmed
        sim.send(.run(.fault))
        try check(!sim.platform.completeMembership && sim.readback != confirmed && sim.platform.confirmed == confirmed,
                  "partial effect replaced ledger")
        try check(sim.scene.displays[0].windows.filter { $0.divergentFrame != nil }.count == 1
                  && sim.scene.slots[8].freshness == .stale, "uncertainty projection")
        let saved = sim.state
        sim.send(.run(.resize(-5)))
        try check(sim.state == saved && sim.scene.events.first?.status == .refused, "retried divergent edit")
        try advance(&sim, to: boundary)
        try check(!sim.activeLease && sim.broker.reservations == 0 && sim.scene.lease.widget == nil
                  && sim.cleanupPending, "cleanup should be fenced during uncertain owner readback")
        sim.send(.run(.recover))
        try check(sim.state.allocations.isEmpty && sim.readback == sim.platform.confirmed && !sim.cleanupPending,
                  "recovery did not release allocation")
        try advance(&sim, to: 120)
    }
    var torn = DesktopSession()
    torn.send(.run(.allocate))
    torn.send(.run(.fault))
    torn.send(.run(.secondary))
    try check(!torn.activeLease && torn.cleanupPending && !torn.scene.lease.suspended
              && torn.scene.lease.cleanupPending && torn.scene.lease.widget == nil,
              "failed detach claimed completed suspension")
    try check(torn.scene.events.first?.status == .refused
              && !torn.scene.events.contains { $0.title == "Allocation suspended" }
              && torn.state.allocations.count == 1 && torn.scene.displays[1].windows.isEmpty
              && torn.readback.windows.filter { $0.space == q && $0.visibility == .visible }.count == 3,
              "fence hid remaining cleanup")
    torn.send(.run(.recover))
    try check(torn.state.panels.count == 2 && torn.state.allocations.isEmpty
              && !torn.cleanupPending && !torn.scene.lease.suspended && torn.readback == torn.platform.confirmed,
              "recovery falsely removed the external display")

    var replace = DesktopSession(scenario: .revocation)
    replace.send(.run(.revoke))
    replace.send(.run(.allocate))
    let seed = replace.scene
    try check(seed.lease.generation != 7 && seed.lease.summary == "0 verified · 0 unknown · 0 cancelled",
              "re-enrollment failed")
    try advance(&replace, to: 62)
    try check(replace.scene.lease.active && replace.broker.totals.offered == 0
              && replace.scene.displays[1] == seed.displays[1], "script replaced or revoked wrong grant")
    replace.send(.run(.secondary))
    try check(replace.scene.lease.suspended && !replace.activeLease, "allocation not suspended")
    replace.send(.run(.secondary))
    try check(replace.scene.displays[1].generation == 3 && !replace.scene.displays[1].agent
                && !replace.activeLease && replace.scene.lease.widget == nil, "ID reuse")
    replace.send(.run(.pick(11)))
    try check(replace.scene.events.first?.status == .refused && replace.scene.selectedSlot == 9,
              "stale agent window acquired foreground")

    var recovery = DesktopSession(scenario: .recovery)
    try advance(&recovery, to: 7)
    try check(recovery.platform.uncertainSpaces == [nine], "partial state missing")
    try advance(&recovery, to: 22)
    try check(recovery.platform.completeMembership && recovery.state.trees[nine]?.parentShare(
        of: recovery.selectedWindow!.id)?.share == .init(55, 100), "recovery after writer handoff")
    let epoch = recovery.platform.fence.source.epoch
    try advance(&recovery, to: 30)
    let before = recovery.state
    try check(recovery.scene.slots.allSatisfy { $0.occupancy == nil && $0.freshness == .unknown },
              "source gap appeared complete")
    recovery.send(.run(.newWindow))
    try check(recovery.state == before && recovery.scene.events.first?.status == .refused, "gap admitted new work")
    try advance(&recovery, to: 38)
    try check(recovery.platform.fence.source.epoch > epoch && recovery.platform.completeMembership, "reseed")
}
