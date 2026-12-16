import AppKit
import HalcyonActivity
import HalcyonAppearance
import HalcyonEvents
import HalcyonNotifications
import HalcyonUI
import OfflineMetrics

/// A private store and matching production feed. Never post on a login topic
/// or open a visible window. The runner records every sample in order.
extension Checks {
    static func benchmark(_ temp: URL) throws {
        var table: [String: [[UInt64]]] = [:]
        for clients in [1, 24] {
            table["subscribers\(clients)"] = try deliveryCost(temp, clients: clients)
        }
        table["paced24"] = try deliveryCost(temp, clients: 24, paced: true)
        table["card"] = try paintCost(temp)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        print(String(decoding: try encoder.encode(table), as: UTF8.self))
    }

    private static func sample(_ start: TaskSample, _ end: TaskSample, _ stage: UInt64) -> [UInt64] {
        [end.uptimeNs - start.uptimeNs, stage, end.cpuNs - start.cpuNs, end.energyNJ - start.energyNJ,
         end.physicalBytes, end.residentBytes, end.interrupts - start.interrupts]
    }

    private static func deliveryCost(_ temp: URL, clients: Int, paced: Bool = false) throws -> [[UInt64]] {
        let signal = EventSignal(.activity, isolated: UUID())
        let store = Journal(root: temp.appendingPathComponent("timing-\(clients)-\(paced)"))
        try store.append(Array(repeating: entry(.bar, .info, .ready), count: Timeline.limit))
        let inbox = Inbox(journal: store, signal: signal)
        inbox.start { false }
        defer { inbox.stop() }
        try pump { inbox.subscribed && inbox.timeline.rows.count == Timeline.limit }
        let scope = ViewScope()
        defer { scope.close() }
        var marks = Array(repeating: Int64(0), count: clients)
        var delivered: UInt64 = 0
        for index in marks.indices {
            scope.bind({ inbox.timeline.rows.first?.id ?? 0 }) { mark in
                delivered = DispatchTime.now().uptimeNanoseconds
                marks[index] = mark
            }
        }
        var rows = [[UInt64]]()
        for index in 1...105 {
            // The pause is outside the measured transaction. The other
            // populations submit again immediately after the last consumer.
            if paced { Thread.sleep(forTimeInterval: 0.025) }
            let update = entry(.capture, .info, .imageSaved)
            let sequence = Int64(Timeline.limit + index)
            let start = TaskSample.read()
            try store.append([update])
            let persisted = DispatchTime.now().uptimeNanoseconds
            try expect(signal.publish(), "wake consumers")
            try pump { marks.allSatisfy { $0 == sequence } }
            let end = TaskSample.read()
            try expect(inbox.timeline.status == .current && inbox.timeline.rows.count == Timeline.limit, "no gaps")
            if index > 5 {
                var measurement = sample(start, end, persisted - start.uptimeNs)
                measurement[0] = delivered - start.uptimeNs
                rows.append(measurement)
            }
        }
        return rows
    }

    private static func paintCost(_ temp: URL) throws -> [[UInt64]] {
        let signal = EventSignal(.activity, isolated: UUID())
        let store = Journal(root: temp.appendingPathComponent("paint"))
        try store.append(Array(repeating: entry(.bar, .warning, .workspaceFeed, .stale), count: Timeline.limit))
        let inbox = Inbox(journal: store, signal: signal)
        inbox.start { false }
        defer { inbox.stop() }
        try pump { inbox.subscribed && inbox.timeline.rows.count == Timeline.limit }
        guard let size = ActivityCard.size(available: CGSize(width: 800, height: 600)) else { throw Failure("size") }
        let card = ActivityCard(size: size, theme: .storm, inbox: inbox, dismiss: {})
        defer { card.stop() }
        guard let bitmap = card.bitmapImageRepForCachingDisplay(in: card.bounds) else { throw Failure("bitmap") }
        var rows = [[UInt64]]()
        for i in 0..<106 {
            autoreleasepool {
                let start = TaskSample.read()
                card.apply(i.isMultiple(of: 2) ? .mocha : .storm)
                card.layoutSubtreeIfNeeded()
                let applied = DispatchTime.now().uptimeNanoseconds
                card.cacheDisplay(in: card.bounds, to: bitmap)
                let end = TaskSample.read()
                if i >= 6 { rows.append(sample(start, end, applied - start.uptimeNs)) }
            }
        }
        try expect(card.window == nil && card.subviews.compactMap { $0 as? StatusRow }.count == 6,
                   "detached six-row workload")
        return rows
    }
}
