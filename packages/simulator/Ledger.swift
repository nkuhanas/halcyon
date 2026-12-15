import DesktopCore

package enum SimWriter: String, Sendable {
    case reference, halcyon, rescue, none, blocked
}

// A cold reconstruction may start at the same numeric sequence and login.
// Keep the in-memory producer witness out of replay and wire representations.
package final class SimOrigin: Equatable, Sendable {
    package static func == (lhs: SimOrigin, rhs: SimOrigin) -> Bool { lhs === rhs }
}

package struct SimCursor: Equatable, Sendable {
    package let origin: SimOrigin
    package let session: SessionID
    package let context: UInt64
    package let epoch: UInt64
    package let sequence: UInt64

    package init(origin: SimOrigin, session: SessionID, context: UInt64 = 1, epoch: UInt64, sequence: UInt64) {
        self.origin = origin
        self.session = session
        self.context = context
        self.epoch = epoch
        self.sequence = sequence
    }
}

package struct SimFence: Equatable, Sendable {
    package let cursor: SimCursor
    package let source: Stamp
    package let writer: SimWriter
    package let writerGeneration: UInt64
    package let topology: UInt64
    package let policy: UInt64
}

package struct SimStatus: Equatable, Sendable {
    package let fence: SimFence
    package let pending: Set<UInt64>
    package let quarantined: [UInt64: SimReceipt.Outcome]
    package let uncertainSpaces: Set<SpaceID>
    package let quality: Quality
}

package struct SimSnapshot: Equatable, Sendable {
    package let status: SimStatus
    package let confirmed: SimScene
    package var fence: SimFence { status.fence }
    package var cursor: SimCursor { fence.cursor }
    package var completeMembership: Bool { status.quality == .verified }
    package var uncertainSpaces: Set<SpaceID> { status.uncertainSpaces }
}

package struct SimChange: Equatable, Sendable {
    package let status: SimStatus
    package let displays: [SimDisplay]
    package let edits: [SimEdit]

    var cost: Int {
        edits.count + displays.count + status.pending.count + status.quarantined.count
            + status.uncertainSpaces.count
    }
}

package enum SimUpdates: Equatable, Sendable {
    case changes([SimChange])
    case gap
}

// The internal full-trust stream has no per-client tail. Overrun freezes a
// subscriber until a new atomic seed. Delegated clients use the scoped R2 feed.
struct SimHistory: Sendable {
    private var ring: [SimChange?]
    private var epoch: UInt64 = 0
    private var oldest: UInt64 = 0
    private var retained = 0
    private let rowLimit = 8_192

    init(limit: Int) {
        ring = Array(repeating: nil, count: limit)
    }

    mutating func append(_ event: SimChange) {
        let cursor = event.status.fence.cursor
        let capacity = UInt64(ring.count)
        // A single large reflow may exceed the retention budget. Deliver a
        // gap to old consumers and resume with the next seed, never a prefix.
        if epoch != cursor.epoch || event.cost > rowLimit {
            ring = Array(repeating: nil, count: ring.count)
            epoch = cursor.epoch
            oldest = cursor.sequence
            retained = 0
            if event.cost > rowLimit { return }
        }
        while cursor.sequence - oldest >= capacity || retained + event.cost > rowLimit {
            let index = Int(oldest % capacity)
            retained -= ring[index]?.cost ?? 0
            ring[index] = nil
            oldest += 1
        }
        ring[Int(cursor.sequence % capacity)] = event
        retained += event.cost
    }

    func updates(after cursor: SimCursor, current: SimCursor) -> SimUpdates {
        guard cursor.origin == current.origin, cursor.session == current.session, cursor.context == current.context, cursor.epoch == current.epoch,
            cursor.sequence <= current.sequence, current.sequence - cursor.sequence <= UInt64(ring.count)
        else { return .gap }
        var result: [SimChange] = []
        var next = cursor.sequence
        while next < current.sequence {
            next += 1
            guard let change = ring[Int(next % UInt64(ring.count))],
                change.status.fence.cursor.epoch == current.epoch, change.status.fence.cursor.sequence == next
            else { return .gap }
            result.append(change)
        }
        return .changes(result)
    }
}

// Applies a contiguous batch atomically. A source gap can arrive with perfect
// delivery and is reflected in the quality field of the current projection.
package struct SimReplica: Sendable {
    package private(set) var snapshot: SimSnapshot
    package private(set) var needsSeed = false

    package init(seed: SimSnapshot) { snapshot = seed }

    package mutating func receive(_ updates: SimUpdates) {
        guard !needsSeed, case .changes(let changes) = updates else {
            needsSeed = true
            return
        }
        var state = snapshot
        for change in changes {
            let cursor = change.status.fence.cursor
            guard cursor.origin == state.cursor.origin, cursor.session == state.cursor.session, cursor.context == state.cursor.context,
                cursor.epoch == state.cursor.epoch
            else {
                needsSeed = true
                return
            }
            if cursor.sequence <= state.cursor.sequence { continue }
            guard cursor.sequence - state.cursor.sequence == 1,
                let scene = state.confirmed.merging(change.edits, displays: change.displays)
            else {
                needsSeed = true
                return
            }
            state = SimSnapshot(status: change.status, confirmed: scene)
        }
        snapshot = state
    }
}
