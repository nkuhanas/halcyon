import Darwin
import DesktopCore
import Dispatch
import Foundation
import OfflineDesktop
import OfflineMetrics
import WindowPlanner

private struct Distribution: Encodable {
    let p50, p95, p99, max: UInt64
    init(_ raw: [UInt64]) {
        let ordered = raw.sorted()
        func rank(_ n: Int) -> UInt64 { ordered[(ordered.count * n + 99) / 100 - 1] }
        p50 = rank(50)
        p95 = rank(95)
        p99 = rank(99)
        max = rank(100)
    }
}

private struct Measurement: Encodable {
    let workload: String
    let windows, warmups, count, changed: Int
    let latencyNs, threadCPUNs: Distribution
    let before, after: TaskSample
}

private func timed(_ name: String, _ windows: Int, iterations: Int = 1_000,
                   _ sample: (Int) throws -> Int) throws {
    let warmups = 64
    #if MEASURE_HEAP
    // The optional, process-local lab meter is linked only by profile-offline.sh.
    // Profiling perturbs timings. Keep its counts out of the latency trials.
    for i in 0..<warmups { _ = try sample(i) }
    bench_begin("\(name).\(windows)", iterations)
    var changed = 0
    for i in 0..<iterations {
        let start = now_ns()
        changed += try sample(i)
        bench_sample(now_ns() - start)
    }
    bench_end(UInt64(changed), UInt64(iterations), 0, 0, 0)
    #else
    var times = [UInt64]()
    var cpu = [UInt64]()
    cpu.reserveCapacity(iterations)
    times.reserveCapacity(iterations)
    for i in 0..<warmups { _ = try sample(i) }
    var total = 0
    let before = TaskSample.read()
    for i in 0..<iterations {
        let c = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        let t = DispatchTime.now().uptimeNanoseconds
        total += try sample(i)
        times.append(DispatchTime.now().uptimeNanoseconds - t)
        cpu.append(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - c)
    }
    let after = TaskSample.read()
    let row = Measurement(workload: name, windows: windows, warmups: warmups, count: iterations,
                          changed: total, latencyNs: Distribution(times), threadCPUNs: Distribution(cpu),
                          before: before, after: after)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    print(String(decoding: try encoder.encode(row), as: UTF8.self))
    #endif
}

// A row of equal, nontrivial leaf widths lets a 999-deep comb and a balanced
// tree exercise the same resize, minimum and topology work without zero pixels.
private func workload(_ count: Int, skew: Bool) throws -> LayoutState {
    let session = SessionID("benchmark")
    var nodes: [Int: Node] = [:]
    var pending = [(1, 0..<count)]
    var next = 2
    while let (id, range) = pending.popLast() {
        if range.count == 1 {
            let i = UInt64(range.lowerBound + 1)
            let ref = WindowID(session: session, epoch: 1, generation: i)
            nodes[id] = .leaf(ManagedWindow(id: ref, alias: i, process: 1, birth: 7, minimum: .init(8, 10)))
        } else {
            let n = skew ? 1 : range.count / 2
            let split = range.lowerBound + n
            nodes[id] = .branch(.horizontal, Fraction(n, range.count), next, next + 1)
            pending.append((next, range.lowerBound..<split))
            pending.append((next + 1, split..<range.upperBound))
            next += 2
        }
    }
    let tree = WorkspaceTree(space: Space(fourteen, .owner), root: 1, nodes: nodes,
                             history: [WindowID(session: session, epoch: 1, generation: UInt64(count))])
    return try LayoutState(
        session: session, epoch: 1, policy: .init(gap: 1), panels: [mainPanel(count), extraPanel(count, 2)],
        seeds: [tree], selected: fourteen)
}

private func mainPanel(_ count: Int) -> Panel {
    Panel(id: DisplayID(session: SessionID("benchmark"), epoch: 1, generation: 1), number: 1,
          model: "Main", builtIn: true, main: true, scale: 2, usable: .init(0, 68, count * 48 - 1, 1600))
}

private func extraPanel(_ count: Int, _ gen: UInt64) -> Panel {
    Panel(id: DisplayID(session: SessionID("benchmark"), epoch: 1, generation: gen), number: 2,
          model: "Extra", builtIn: false, main: false, scale: 1,
          usable: .init(-count * 32, 34, count * 32 - 1, 800))
}

private enum Operation: String, CaseIterable {
    case resize, focus, move, joinClose, send, topology
}

private func layoutCost(_ count: Int, skew: Bool, operation: Operation, integrated: Bool) throws {
    var state = try workload(count, skew: skew)
    var desktop = try DesktopMachine(seed: state)
    let window = state.trees[fourteen]!.leaves.last!
    let sibling = state.trees[fourteen]!.leaves[count - 2]
    // Update a distinct inventory on each membership change. R8 rebuilds
    // evidence from independent readback for every integrated turn.
    var identities = Set(state.trees[fourteen]!.leaves.reversed())
    var other = Set<ManagedWindow>()
    var newest = window
    var gen: UInt64 = 2
    let path = integrated ? "bridge" : "planner"
    let kind = skew ? "skew" : "balanced"
    try timed("\(path)-\(kind)-\(operation.rawValue)", count, iterations: integrated ? 256 : 1_000) { i in
        let edit: LayoutEdit
        let forward = i.isMultiple(of: 2)
        var arrival: [Arrival] = []
        switch operation {
        case .topology:
            if forward { edit = .screens([mainPanel(count)]) }
            else { gen += 1; edit = .screens([mainPanel(count), extraPanel(count, gen)]) }
        case .resize:
            edit = .resize(window, fourteen, forward ? Fraction(2, 5) : Fraction(3, 5))
        case .focus:
            edit = .focus(forward ? window : sibling, fourteen, forward ? .left : .right)
        case .move:
            edit = .move(window, fourteen, forward ? .left : .right)
        case .send:
            edit = forward ? .send(window, from: fourteen, to: nine, .init())
                : .send(window, from: nine, to: fourteen, .init(direction: .right, anchor: sibling.id, required: true))
        case .joinClose:
            if forward {
                let id = WindowID(session: window.id.session, epoch: 1, generation: state.version.revision + UInt64(count))
                newest = ManagedWindow(id: id, alias: id.generation, process: 1, birth: 7, minimum: .init(8, 10))
                arrival = [Arrival(newest, in: fourteen)]
                edit = .insert(newest, fourteen, .init(direction: .right, anchor: window.id, required: true))
            } else { edit = .remove(newest, fourteen) }
        }
        let changes: Int
        if integrated {
            let prepared = try desktop.prepare(edit, tick: desktop.state.version.tick + 1)
            let result = try desktop.submit(prepared)
            guard result.outcome == .verified else { throw CheckFailure("unverified bridge operation") }
            changes = prepared.plan.changes.count
        } else {
            let v = state.version
            var evidence: [SpaceID: TreeEvidence] = [:]
            for space in edit.affected(in: state) {
                guard let tree = state.trees[space] else { throw CheckFailure("missing tree") }
                evidence[space] = TreeEvidence(version: tree.version, members: space == fourteen ? identities : other,
                                               membership: .verified, geometry: .verified)
            }
            let cut = LayoutObservation(
                base: v, stamp: .init(epoch: 1, sequence: v.source.sequence + 1), tick: v.tick + 1,
                topology: .verified, visible: Set(state.visible.map { VisibleSlot($0.key, $0.value) }),
                inventory: .trees(evidence), arrivals: arrival)
            let intent = LayoutIntent(cause: v.revision, expected: v, edit: edit)
            let plan = try LayoutPlanner.plan(prior: state, observation: cut, intent: intent, policy: state.policy).get()
            state = try plan.applying(to: state, observation: cut, policy: state.policy)
            changes = plan.changes.count
        }
        switch operation {
        case .joinClose:
            if forward { identities.insert(newest) } else { identities.remove(newest) }
        case .send:
            if forward { identities.remove(window); other.insert(window) }
            else { other.remove(window); identities.insert(window) }
        case .focus:
            guard changes == 0 && state.trees[fourteen]?.selected == (forward ? sibling : window).id else {
                throw CheckFailure("missed logical focus")
            }
            return 0
        default: break
        }
        guard changes == (operation == .topology ? count : 2) else {
            throw CheckFailure("\(operation) unexpected delta \(changes)")
        }
        return changes
    }
}

private func interactive() throws {
    for load in [false, true] {
        var session = DesktopSession(scenario: load ? .revocation : .sandbox)
        try advance(&session, to: 23)
        try check(session.broker.totals.unresolved == (load ? 2 : 0), "wrong owner load")
        // A primary resize invalidates the queued platform cut on warmup.
        // Keep the issued model unresolved for the entire timed interval.
        let held = load ? 1 : 0
        try timed(load ? "owner-while-agent-held" : "owner-alone", session.platform.confirmed.windows.count) { i in
            session.send(.run(.resize(i.isMultiple(of: 2) ? 5 : -5)))
            let snapshot = session.scene
            guard snapshot.events.first?.status == .verified, snapshot.selectedWindow == 1,
                snapshot.displays[0].windows.count == 2, snapshot.lease.outstanding == held else { throw CheckFailure("owner operation lost") }
            return 2
        }
        // Keep the same primary panel and the same two owner leaves in
        // both cohorts. Each switch publishes a new slot projection and
        // changes both leaves' physical visibility in the simulator.
        let name = load ? "navigation-while-agent-held" : "navigation-alone"
        let original = session.state.trees[nine]
        try timed(name, session.platform.confirmed.windows.count) { i in
            let empty = i.isMultiple(of: 2)
            let slot = empty ? 4 : 9
            session.send(.run(.select(slot)))
            let view = session.scene
            guard view.events.first?.status == .verified, view.selectedSlot == slot,
                view.slots[slot - 1].visible, view.slots[slot - 1].focused,
                view.displays[0].windows.count == (empty ? 0 : 2),
                view.lease.active == load, session.broker.totals.unresolved == held
            else { throw CheckFailure("owner navigation lost or displaced agent work") }
            return 2
        }
        try check(session.state.trees[nine] == original && session.readback == session.platform.confirmed,
                  "navigation changed membership or missed readback")
        try advance(&session, to: 120)
        try check(session.broker.totals.unresolved == 0, "unsettled grant")
    }
    var primed = DesktopSession(scenario: .revocation)
    try advance(&primed, to: 25)
    try check(primed.scene.lease.outstanding == 2, "wrong pre-revocation load")
    try timed("revoke-to-owner-view", primed.platform.confirmed.windows.count) { _ in
        var turn = primed
        turn.send(.next)
        let view = turn.scene
        guard !view.lease.active, view.lease.widget == nil, turn.ownerTicks == 26,
            turn.broker.totals.unresolved == 0 else { throw CheckFailure("revocation incomplete") }
        return 1
    }
}

func costs(short: Bool) throws {
    try timed("clock-pair", 0) { _ in 0 }
    for n in [30, 150, 1_000] {
        for skew in [false, true] {
            for op in Operation.allCases where !short || op == .resize {
                try layoutCost(n, skew: skew, operation: op, integrated: false)
                if !short && !skew && (op == .resize || op == .topology) {
                    try layoutCost(n, skew: false, operation: op, integrated: true)
                }
            }
        }
    }
    try interactive()
}
