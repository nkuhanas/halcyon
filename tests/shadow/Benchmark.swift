import Dispatch
import Foundation
import OfflineMetrics
import ShadowPlanning
import WindowInventory

private struct Trial: Encodable {
    let operation: String
    let warmups, n: Int
    let p50Ns, p95Ns, p99Ns, maxNs: UInt64
    let before, after: TaskSample
}

func benchmark() throws {
    let seed = InventoryFixture.desktop().inventory
    let draft = try checked(seed)
    let warmups = 128, n = 4096
    for (name, command) in [("split", ShadowAction.split(.down)), ("resize", .resize(5)), ("solo", .solo)] {
        var times: [UInt64] = []
        times.reserveCapacity(n)
        var before = TaskSample.read()
        for offset in -warmups..<n {
            if offset == 0 { before = .read() }
            var session = draft
            let start = DispatchTime.now().uptimeNanoseconds
            session.send(command, at: now)
            let elapsed = DispatchTime.now().uptimeNanoseconds - start
            try expect(session.scene.phase == .proposed && session.scene.rows != draft.scene.rows, "unchanged trial")
            if offset >= 0 { times.append(elapsed) }
        }
        let after = TaskSample.read()
        times.sort()
        let row = Trial(operation: name, warmups: warmups, n: n, p50Ns: times[n / 2 - 1],
                        p95Ns: times[(95 * n + 99) / 100 - 1], p99Ns: times[(99 * n + 99) / 100 - 1],
                        maxNs: times[n - 1], before: before, after: after)
        print(String(decoding: try JSONEncoder().encode(row), as: UTF8.self))
    }
}
