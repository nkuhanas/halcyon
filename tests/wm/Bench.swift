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
        guard let cmd = Shortcut.all.first(where: { $0.command == .workspace(number) })?.command else {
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
