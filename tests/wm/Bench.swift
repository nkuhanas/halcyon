import Darwin
import DesktopCore
import Foundation
import OfflineMetrics
import OwnerDesktop
import WindowPlanner
import WindowSession

// Cost of a normalized workspace intent up to and including an independent
// synthetic readback. This deliberately excludes AppKit, Carbon, AX and
// WindowServer delivery. A single process serves every switch.
private struct Cohort: Encodable {
    let windows, requests, admitted, completed, frameChanges, warmup, iterations: Int
    let cpuNS, footprintBytes, residentBytes: UInt64
    let planningNS, transactionNS: [UInt64]
}

func benchmark(windows: Int, iterations: Int) throws {
    let rig = try Rig()
    let port = Simulation()
    var residents: [Resident] = []
    for index in 0..<windows {
        let w = rig.window(UInt64(index + 1))
        let x = index % 20 < 10 ? 0 : -1920
        let rect = Rect(x + (index / 20) * 200, 44, 200, 400)
        port.frames[w] = rect
        residents.append(Resident(w, slot: index % 20 + 1, frame: rect))
    }
    let initial = try OwnerDesk(session: rig.session, screens: rig.screens,
                                visible: [1, 11], selected: 1, adopting: residents, focused: nil)
    let tx = Transactions(initial, port)
    try tx.apply(.acquire)
    let sequence = Array(2...10) + [1] + Array(12...20) + [11]
    let requests = iterations * sequence.count
    let routes = sequence.map { number -> Command in
        guard let cmd = Command.named("workspace.\(number)", slots: Set(1...20)) else {
            fatalError("Missing numbered slot")
        }
        return cmd
    }
    let inbox = OwnerInbox()
    func select(_ command: Command) throws -> Outcome {
        let stamp = FocusStamp(tx.desk.selection, activation: 1)
        guard inbox.offer(command, at: clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW), pointer: nil, focus: stamp),
              let sample = inbox.take(), let slot = sample.destination,
              let outcome = try tx.navigate(slot, current: { inbox.current(sample.sequence) }) else {
            fatalError("Uncontended navigation rejected")
        }
        inbox.finish(sample, verified: true)
        return outcome
    }
    for cmd in routes { _ = try select(cmd) }
    var plans = [UInt64](), times = [UInt64]()
    plans.reserveCapacity(requests)
    times.reserveCapacity(requests)
    let baseline = (tx.writes, tx.commits)
    let begin = TaskSample.read()
    for _ in 0..<iterations {
        for (index, command) in routes.enumerated() {
            let start = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)
            let result = try select(command)
            times.append(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) - start)
            plans.append(result.planNS)
            check(tx.desk.selected == sequence[index])
        }
    }
    let end = TaskSample.read()
    check(!tx.uncertain && tx.commits - baseline.1 == requests && tx.desk.members.count == windows)
    check(tx.writes - baseline.0 == 2 * windows * iterations && tx.desk.visible == [1, 11])
    let stats = Cohort(windows: windows, requests: requests, admitted: requests, completed: tx.commits - baseline.1,
                       frameChanges: tx.writes - baseline.0, warmup: sequence.count, iterations: iterations,
                       cpuNS: end.cpuNs - begin.cpuNs, footprintBytes: end.physicalBytes, residentBytes: end.residentBytes,
                       planningNS: plans, transactionNS: times)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    print(String(decoding: try encoder.encode(stats), as: UTF8.self))
}
// Exercise the resident page projection and every order/readback step.
// Synthetic stacks only. Do not charge a fake sleep or claim AX latency.
private struct FloatCohort: Encodable {
    let tiles, floats, warmup, pairs, submitted, verified, unconfirmed: Int
    let cpuNS, footprintBytes, residentBytes: UInt64
    let orderedNS, repairNS: [UInt64]
}

func benchmarkFloats() throws {
    let warmup = 20, pairs = 2_000
    var cohorts: [FloatCohort] = []
    for count in [1, 3, 8] {
        var rig = try Rig(fold: true)
        try rig.finish(.acquire)
        let floats = (0..<count).map { rig.window(UInt64(10 + $0)) }
        for (offset, id) in floats.enumerated() {
            rig.frames[id] = Rect(48 + offset * 12, 88, 511, 451)
            try rig.finish(.arrived(id, 1, Placement(), floating: true))
        }
        try rig.finish(.noticed(rig.a))
        let initial = rig.frames
        var order = FloatingOrder()
        func measure(_ covered: Bool, sequence: Int) -> UInt64 {
            let top = sequence % count
            let front = Array(floats[top...]) + floats[..<top]
            let target = front + [rig.a, rig.b]
            var rows = covered ? [rig.a] + front + [rig.b] : target
            let start = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)
            for index in 0...count {
                let cut = FloatingOrder.Cut(FloatingPage(rig.desk)!, frontToBack: rows, focused: rig.a,
                                            activation: 1, intent: UInt64(sequence))!
                let now = UInt64(sequence * (count + 1) + index) * 12_000_000
                switch order.next(cut, now: now) {
                case .idle:
                    let elapsed = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) - start
                    check(index == (covered ? count : 0) && rows == target)
                    return elapsed
                case .raise(let id):
                    check(covered && index < count && id == front[count - 1 - index])
                    order.submitted(id, from: cut, now: now)
                    rows.removeAll { $0 == id }
                    rows.insert(id, at: 0)
                case .observe: fatalError("Unexpected wait after an exact reply")
                }
            }
            fatalError("Unbounded order repair")
        }
        for i in 0..<warmup {
            _ = measure(false, sequence: i)
            _ = measure(true, sequence: i)
        }
        order = FloatingOrder()
        var ordered: [UInt64] = [], repair: [UInt64] = []
        ordered.reserveCapacity(pairs)
        repair.reserveCapacity(pairs)
        let begin = TaskSample.read()
        for i in 0..<pairs {
            ordered.append(measure(false, sequence: i))
            repair.append(measure(true, sequence: i))
        }
        let end = TaskSample.read()
        guard let summary = order.summary else { fatalError("Missing stack receipts") }
        check(summary.submitted == pairs * count && summary.verified == summary.submitted && summary.unconfirmed == 0)
        check(rig.desk.selection == rig.a && rig.frames == initial)
        cohorts.append(FloatCohort(tiles: 2, floats: count, warmup: warmup, pairs: pairs,
                                   submitted: summary.submitted, verified: summary.verified, unconfirmed: summary.unconfirmed,
                                   cpuNS: end.cpuNs - begin.cpuNs, footprintBytes: end.physicalBytes,
                                   residentBytes: end.residentBytes, orderedNS: ordered, repairNS: repair))
    }
    print(String(decoding: try JSONEncoder().encode(cohorts), as: UTF8.self))
}

// Compare the same absolute key with and without the settled-page check.
// Both use the production inbox and state owner. No OS focus, display,
// AX read, rendering or actor hop is represented by this fixture.
private struct SelectionCost: Encodable {
    let windows, warmup, iterations, comparisonsPerBatch, unchanged, fastReads, oldReads: Int
    let changedGuardBatchNS, unchangedNS, transactionNS: [UInt64]
}

func benchmarkSelections() throws {
    var r = try Rig()
    try r.finish(.acquire)
    let port = Simulation()
    port.frames = r.frames
    port.sequence = r.seq + 1
    let tx = Transactions(r.desk, port)
    try tx.apply(.owner(OwnerIntent(.workspace(1))))
    let queue = OwnerInbox()
    let warmup = 32, count = 1_000, batch = 256
    var reads = 0
    port.onRead = { _ in reads += 1 }
    let writes = tx.writes
    func key(_ slot: Int) -> Sample {
        let stamp = FocusStamp(tx.desk.selection, activation: 1)
        check(queue.offer(.workspace(slot), at: 1, pointer: nil, focus: stamp, home: 1,
                          revision: tx.desk.layout.version.revision))
        return queue.take()!
    }
    func select(fast: Bool) throws {
        let event = key(1)
        if fast {
            check(tx.repeatsSelection(event) && queue.current(event.sequence))
        } else {
            check(try tx.navigate(1, current: { queue.current(event.sequence) }) != nil)
        }
        queue.finish(event, verified: !fast, unchanged: fast)
    }
    func clock() -> UInt64 { clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) }
    let changed = key(10)
    func guardCost() -> UInt64 {
        let start = clock()
        for _ in 0..<batch { check(!tx.repeatsSelection(changed)) }
        return clock() - start
    }
    for _ in 0..<warmup {
        _ = guardCost()
        try select(fast: true)
        try select(fast: false)
    }
    var fastReads = 0
    var different: [UInt64] = [], unchanged: [UInt64] = [], transaction: [UInt64] = []
    different.reserveCapacity(count)
    unchanged.reserveCapacity(count)
    transaction.reserveCapacity(count)
    reads = 0
    for i in 0..<count {
        different.append(guardCost())
        for fast in [i.isMultiple(of: 2), !i.isMultiple(of: 2)] {
            let initial = reads
            let start = clock()
            try select(fast: fast)
            let elapsed = clock() - start
            if fast {
                fastReads += reads - initial
                unchanged.append(elapsed)
            } else { transaction.append(elapsed) }
        }
    }
    check(tx.writes == writes && port.frames == r.frames && tx.desk.selected == 1)
    check(fastReads == 0 && reads == 2 * count && queue.counts.unchanged == count + warmup)
    let result = SelectionCost(windows: r.frames.count, warmup: warmup, iterations: count,
                               comparisonsPerBatch: batch, unchanged: (queue.counts.unchanged ?? 0) - warmup,
                               fastReads: fastReads, oldReads: reads - fastReads, changedGuardBatchNS: different,
                               unchangedNS: unchanged, transactionNS: transaction)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    print(String(decoding: try encoder.encode(result), as: UTF8.self))
}
