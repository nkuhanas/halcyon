import Foundation
import HalcyonActivity
import HalcyonEvents
import Synchronization

extension Checks {
    static func publish(_ base: URL, id: UUID) throws {
        let topic = EventSignal(.activity, isolated: id)
        let journal = Journal(root: base)
        try journal.append([row(ActivityItem.now, .warning, .wm),
                            row(ActivityItem.now, .error, .capture)])
        for _ in 0..<50 { try expect(topic.publish(), "publish") }
    }

    @MainActor private static func pump(_ done: () -> Bool, seconds: Double = 5) throws {
        let end = Date(timeIntervalSinceNow: seconds)
        while !done() && Date() < end {
            _ = RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.002))
        }
        try expect(done(), "event wait expired")
    }

    @MainActor static func subscriptions(_ temp: URL) throws {
        let id = UUID()
        let topic = EventSignal(.activity, isolated: id)
        let folder = temp.appendingPathComponent("stream")
        let store = Journal(root: folder)
        let feed = store.feed(limit: 8, signal: topic)
        var delivered = [ActivityDelivery]()
        var failures = 0
        try expect(feed.start { result in
            switch result {
            case .success(let packet): delivered.append(packet)
            case .failure: failures += 1
            }
        }, "listener")
        defer { feed.stop() }
        try pump { !delivered.isEmpty }
        try expect(delivered.first?.kind == .seed && delivered.first?.snapshot.entries.isEmpty == true, "empty seed")
        let peer = Process()
        peer.executableURL = Bundle.main.executableURL
        peer.arguments = ["emit", folder.path, id.uuidString]
        try peer.run()
        try pump { delivered.last?.snapshot.highWater == 2 }
        peer.waitUntilExit()
        // Several invalidations can reach the main run loop while waiting
        // for a slow peer to terminate. Require exactly-once *rows* across
        // the entire sequence, including any empty follow-up read.
        let packets = delivered.dropFirst()
        try expect(peer.terminationStatus == 0 && packets.allSatisfy { $0.kind == .delta && !$0.gap }
                   && packets.flatMap { $0.snapshot.entries.map(\.id) } == [1, 2]
                   && packets.flatMap { $0.snapshot.rows.map(\.item.app) } == [.wm, .capture], "commit before signal")
        // Hints carry no rows. With no committed update a spoofed hint has no effect.
        let before = delivered.count
        topic.publish()
        try pump { delivered.count > before }
        try expect(delivered.dropFirst(before).allSatisfy { $0.snapshot.entries.isEmpty && !$0.gap }, "injected update")
        try store.append(Array(repeating: row(ActivityItem.now), count: 20))
        topic.publish()
        try pump { delivered.last?.snapshot.highWater == 22 }
        try expect(delivered.first { $0.snapshot.highWater == 22 }?.kind == .resync
                   && delivered.first { $0.snapshot.highWater == 22 }?.snapshot.entries.count == 8, "retention gap")
        try FileManager.default.moveItem(at: folder, to: temp.appendingPathComponent("past"))
        try store.append([row(ActivityItem.now, .crash)])
        topic.publish()
        try pump { delivered.last?.snapshot.highWater == 1 }
        try expect(delivered.first { $0.snapshot.highWater == 1 }?.kind == .resync
                   && delivered.first { $0.snapshot.highWater == 1 }?.gap == true, "replaced file lifetime")
        let then = delivered.count
        feed.stop()
        topic.publish()
        let until = Date(timeIntervalSinceNow: 0.05)
        try pump { Date() >= until }
        try expect(delivered.count == then && failures == 0, "stale callback")
        print("PASS · process event, empty seed, delayed store creation, 50 hints, spoof, gap, replacement and cancellation")

        let overlay = EventSignal(.captureSurface, isolated: id)
        let other = EventSignal(.captureSurface, isolated: UUID())
        var hints = 0
        guard let observation = overlay.observe({ hints += 1 }) else { throw Check(name: "overlay signal") }
        topic.publish()
        other.publish()
        let quiet = Date(timeIntervalSinceNow: 0.03)
        try pump { Date() >= quiet }
        try expect(hints == 0, "cross-topic invalidation")
        overlay.publish()
        try pump { hints == 1 }
        observation.cancel()
        overlay.publish()
        let done = Date(timeIntervalSinceNow: 0.03)
        try pump { Date() >= done }
        try expect(hints == 1, "retired overlay invalidation")
        print("PASS · surface topic isolation and callback retirement")

        let blocked = DispatchSemaphore(value: 0)
        let count = Mutex(0)
        var values = [Int]()
        let stalled = EventFeed<Int, Int>(topic) { cursor in
            let turn = count.withLock { total in total += 1; return total }
            if turn == 1 || turn == 3 { _ = blocked.wait(timeout: .now() + 4) }
            return ((cursor ?? 0) + 1, turn)
        }
        stalled.start { if case let .success(number) = $0 { values.append(number) } }
        try pump { count.withLock { $0 } == 1 }
        for _ in 0..<10_000 { stalled.refresh() }
        blocked.signal()
        try pump { values.count == 2 }
        try expect(values == [1, 2] && count.withLock { $0 } == 2, "unbounded resolution")
        stalled.refresh()
        try pump { count.withLock { $0 } == 3 }
        stalled.stop()
        blocked.signal()
        stalled.start { if case let .success(number) = $0 { values.append(number) } }
        try pump { values.last == 4 }
        stalled.stop()
        try expect(values == [1, 2, 4], "late worker delivered to new listener")
        print("PASS · 10,000 invalidations, one in-flight plus one follow-up, no delivery across lifetimes")
    }
}
