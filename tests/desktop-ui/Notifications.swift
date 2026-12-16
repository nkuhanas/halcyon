import AppKit
import HalcyonActivity
import HalcyonAppearance
import HalcyonEvents
import HalcyonNotifications
import HalcyonUI

extension Checks {
    static func entry(_ app: Product, _ level: Severity, _ event: ActivityEvent, _ cause: Cause = .none,
                      time: Int64 = ActivityItem.now) -> ActivityRow {
        ActivityRow(build: "abc123def456", item: ActivityItem(app, session: "0123456789ab", level, event, cause, timeMS: time))
    }

    static func policy(_ temp: URL) throws {
        var policy = BannerPolicy()
        let store = Journal(root: temp.appendingPathComponent("policy"))
        let wall: Int64 = 1_800_000_000_000
        let start = ContinuousClock.now
        var cursor: ActivityCursor?
        func accept(_ second: Int, _ batch: [ActivityRow], limit: Int = 16) throws {
            let now = wall + 1_000 * Int64(second)
            try store.append(batch, now: now)
            let (next, delta) = try store.updates(after: cursor, limit: limit, now: now)
            policy.accept(delta, now: start + .seconds(second), wallMS: now)
            cursor = next
        }
        let crash = entry(.wm, .crash, .failed, .writerCrash, time: wall)
        let stale = entry(.bar, .warning, .workspaceFeed, .stale, time: wall)
        let repaired = entry(.bar, .info, .workspaceFeed, .repaired, time: wall)
        try accept(0, [crash, stale])
        try expect(policy.count == 0, "no seed replay")
        try accept(0, [stale])
        try expect(policy.count == 1 && policy.visible == nil && policy.nextChange == start + .seconds(6),
                   "grace period")
        try accept(4, [repaired])
        try expect(policy.count == 0, "grace period repair")
        try accept(4, [stale])
        policy.advance(to: start + .seconds(10))
        try expect(policy.visible?.item == stale.item, "persistent stale notice")
        try accept(11, [repaired])
        try expect(policy.visible == nil && policy.count == 0, "repair withdraws visible")
        try accept(11, [crash, entry(.wm, .error, .failed, time: wall + 50_000)])
        try expect(policy.count == 0, "past and future excluded")
        let fault = entry(.wm, .error, .checkpoint, .storage, time: wall + 12_000)
        try accept(12, [fault, fault, fault])
        try expect(policy.visible?.item == fault.item && policy.count == 1, "coalescing")
        try accept(13, [entry(.capture, .info, .started, time: wall + 13_000),
                        entry(.capture, .error, .failed, .storage, time: wall + 13_000)])
        try expect(policy.count == 0, "no duplicate capture card")
        try accept(14, [fault])
        try accept(15, [fault, fault, fault], limit: 1)
        try expect(policy.count == 0, "resync withdraws and never replays")
        try accept(16, [fault])
        policy.advance(to: start + .seconds(22))
        try expect(policy.visible == nil && policy.nextChange == nil, "expiry at equality")
        print("PASS · fresh-only banners, grace, repair, duplicate replacement, capture suppression, resync and expiry")
    }

    static func send(_ path: String, _ id: UUID) throws {
        try Journal(root: URL(fileURLWithPath: path)).append([entry(.wm, .crash, .failed, .writerCrash)])
        let signal = EventSignal(.activity, isolated: id)
        for _ in 0..<100 { try expect(signal.publish(), "post from peer") }
    }

    static func delivery(_ temp: URL) throws {
        let directory = temp.appendingPathComponent("live")
        let store = Journal(root: directory)
        let id = UUID()
        let topic = EventSignal(.activity, isolated: id)
        let inbox = Inbox(journal: store, signal: topic)
        @MainActor final class Gate { var allows = true }
        let gate = Gate()
        inbox.start { gate.allows }
        defer { inbox.stop() }
        try pump { inbox.subscribed && inbox.timeline.status == .current }
        try expect(inbox.connection == .live && inbox.batches == 0, "seed is not a live batch")
        let scope = ViewScope()
        var changes = [Int64]()
        scope.bind({ inbox.banner }) { if let line = $0 { changes.append(line.id) } }
        defer { scope.close() }
        let child = Process()
        child.executableURL = Bundle.main.executableURL
        child.arguments = ["emit", directory.path, id.uuidString]
        try child.run()
        try pump { !child.isRunning && !changes.isEmpty }
        child.waitUntilExit()
        try expect(child.terminationStatus == 0 && inbox.batches == 1 && changes == [1] && inbox.timeline.rows.count == 1, "exactly one banner")
        inbox.setMuted(true)
        try expect(inbox.banner == nil, "immediate mute")
        let event = entry(.wm, .error, .checkpoint, .storage)
        func post(_ batch: [ActivityRow], until count: Int64) throws {
            try store.append(batch)
            try expect(topic.publish(), "signal")
            try pump { inbox.timeline.rows.first?.id == count }
        }
        try post([event], until: 2)
        try expect(inbox.banner == nil, "muted logging")
        inbox.setMuted(false)
        gate.allows = false
        try post([event], until: 3)
        try expect(inbox.banner == nil, "occupied surface")
        gate.allows = true
        inbox.setPresented(true)
        try post([event], until: 4)
        try expect(inbox.banner == nil, "no banner during review")
        inbox.setPresented(false)
        try post([event], until: 5)
        try pump { changes == [1, 5] }
        try post(Array(repeating: event, count: 100), until: 105)
        try expect(inbox.connection == .gap && inbox.timeline.rows.count == Timeline.limit && inbox.banner == nil,
                   "bounded catch-up with visible gap")
        inbox.stop()
        try expect(inbox.connection == .paused && !inbox.subscribed && inbox.timeline.rows.isEmpty && inbox.banner == nil, "stop")
        inbox.start { true }
        try pump { inbox.timeline.rows.first?.id == 105 }
        try expect(changes == [1, 5] && inbox.banner == nil, "no replay on reconnect")
        // A temporary unreadable store must not erase the projection behind the cursor.
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path)
        topic.publish()
        try pump { inbox.connection == .unavailable }
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        topic.publish()
        try pump { inbox.timeline.status == .current }
        try expect(inbox.timeline.rows.count == Timeline.limit && inbox.banner == nil, "recovery without replay")
        print("PASS · journal → peer → resolver → UI, burst, mute, contention, 96-row gap, reconnect and read failure")
    }
}
