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
