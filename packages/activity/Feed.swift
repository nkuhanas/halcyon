import HalcyonEvents

/// Local replay cursor. No reusable cross-login credential or desktop identity.
package struct ActivityCursor: Sendable {
    package let epoch: Journal.Epoch?
    package let sequence: Int64
}

package struct ActivityDelivery: Sendable {
    package enum Kind: Sendable, Equatable { case seed, delta, resync }
    package let kind: Kind
    package let snapshot: Journal.Snapshot
    package let gap: Bool
    package let cutoffMS: Int64
}

extension Journal {
    /// Seed and resync replace the current projection. Only a continuous delta
    /// may trigger a new presentation. A cursor can never follow a replaced file.
    package func updates(after cursor: ActivityCursor?, limit: Int, now: Int64 = ActivityItem.now) throws
        -> (ActivityCursor, ActivityDelivery) {
        var page = try read(now: now, after: cursor?.sequence ?? 0, limit: limit)
        var kind: ActivityDelivery.Kind = cursor == nil ? .seed : .delta
        if let cursor {
            let replaced = cursor.epoch != nil && cursor.epoch != page.epoch
            let missing = page.highWater < cursor.sequence || page.highWater - cursor.sequence != Int64(page.entries.count)
            if replaced || missing || page.invalid != 0 {
                kind = .resync
                page = try read(now: now, limit: limit)
            }
        }
        let next = ActivityCursor(epoch: page.epoch, sequence: page.highWater)
        return (next, ActivityDelivery(kind: kind, snapshot: page, gap: kind == .resync || page.invalid != 0,
                                       cutoffMS: now - Int64(page.days) * 86_400_000))
    }

    @MainActor
    package func feed(limit: Int, signal: EventSignal = EventSignal(.activity))
        -> EventFeed<ActivityCursor, ActivityDelivery> {
        EventFeed(signal) { try updates(after: $0, limit: limit) }
    }
}
