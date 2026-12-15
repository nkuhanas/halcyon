import DesktopCore

package struct LeaseProjection: Equatable, Sendable {
    package struct Row: Equatable, Sendable {
        package let target: LeaseWindow
        package let modelRevision: UInt64
    }
    package let display: DisplayID
    package let workspace: SpaceID
    package let rows: [Row]
}

package struct LeaseCursor: Sendable {
    fileprivate let stream: Witness
    package let sequence: UInt64
}

package struct LeaseEvent: Sendable {
    package let cursor: LeaseCursor
    package let projection: LeaseProjection
}

package enum LeaseReplay: Sendable {
    case changes([LeaseEvent])
    case denied, gap
}

// Callbacks hold only an opaque ticket. Pending payloads live exclusively in
// the grant, so revoke drops the entire queue even with a stalled callback.
package struct FrameTicket: Sendable {
    fileprivate let id: Witness
}

struct LeaseFeed: Sendable {
    static let historyLimit = 8
    static let frameLimit = 4
    struct Frame: Sendable {
        let ticket: FrameTicket
        let event: LeaseEvent
        var bytes: [UInt8]?
        var offset = 0
    }

    var projection: LeaseProjection?
    var stream: Witness?
    var sequence: UInt64 = 0
    var history: [LeaseEvent] = []
    var frames: [Frame] = []
    var gap = false

    mutating func publish(_ view: LeaseProjection) {
        guard projection != view else { return }
        projection = view
        guard let stream, !gap else { return }
        guard sequence < .max else {
            invalidate()
            return
        }
        sequence += 1
        let cursor = LeaseCursor(stream: stream, sequence: sequence)
        if history.count == Self.historyLimit { history.removeFirst() }
        history.append(LeaseEvent(cursor: cursor, projection: view))
    }

    mutating func invalidate() {
        gap = true
        frames.removeAll()
        history.removeAll()
    }
}

extension DelegationBroker {
    // Filter before comparison, retention or sequencing. Even the change count
    // must be independent of activity on another workspace.
    @discardableResult
    package mutating func publish(
        _ channel: LeaseChannel, current: LeaseScope, models: [LeaseWindow: UInt64]
    ) -> Bool {
        guard allows(channel, .read), revalidate(channel, current: current) else { return false }
        var rows: [LeaseProjection.Row] = []
        for target in current.windows {
            guard let revision = models[target] else {
                revoke(channel, reason: .unavailable)
                return false
            }
            rows.append(LeaseProjection.Row(target: target, modelRevision: revision))
        }
        rows.sort { $0.target.id.generation < $1.target.id.generation }
        if let old = projection(channel),
            zip(old.rows, rows).contains(where: { $0.modelRevision > $1.modelRevision })
        {
            revoke(channel, reason: .staleRevision)
            return false
        }
        grants[channel.generation]?.feed.publish(
            LeaseProjection(display: current.display, workspace: current.workspace, rows: rows))
        return true
    }

    package func projection(_ channel: LeaseChannel) -> LeaseProjection? {
        guard allows(channel, .read) else { return nil }
        return grants[channel.generation]?.feed.projection
    }

    private func streamAllowed(_ channel: LeaseChannel) -> Bool {
        allows(channel, .read) && allows(channel, .observe)
    }

    // A cut and its stream share a reducer turn. Reseeding replaces the stream
    // witness and makes old tokens permanently ineligible.
    package mutating func subscribe(_ channel: LeaseChannel) -> LeaseEvent? {
        guard streamAllowed(channel), let feed = grants[channel.generation]?.feed,
            feed.stream == nil || feed.gap, let view = feed.projection
        else { return nil }
        let stream = Witness()
        grants[channel.generation]?.feed = LeaseFeed(projection: view, stream: stream)
        return LeaseEvent(cursor: LeaseCursor(stream: stream, sequence: 0), projection: view)
    }

    package mutating func replay(
        _ channel: LeaseChannel, after cursor: LeaseCursor, claiming sequence: UInt64? = nil
    ) -> LeaseReplay {
        guard streamAllowed(channel), let feed = grants[channel.generation]?.feed,
            feed.stream === cursor.stream, cursor.sequence <= feed.sequence,
            sequence == nil || sequence == cursor.sequence
        else { return .denied }
        guard retained(channel, cursor: cursor) else { return .gap }
        return .changes(feed.history.filter { $0.cursor.sequence > cursor.sequence })
    }

    // The encoder and writer can fall behind independently of a replay call.
    // Apply the same retention fence at each point before releasing any data.
    private mutating func retained(_ channel: LeaseChannel, cursor: LeaseCursor) -> Bool {
        guard let feed = grants[channel.generation]?.feed, feed.stream === cursor.stream,
            cursor.sequence <= feed.sequence, !feed.gap
        else { return false }
        if feed.sequence - cursor.sequence > UInt64(feed.history.count) {
            // If a fragment already escaped, close the channel. A fresh stream
            // cannot safely follow that partial frame on the same transport.
            if let head = feed.frames.first, head.offset > 0 {
                revoke(channel, reason: .disconnected)
            } else {
                grants[channel.generation]?.feed.invalidate()
            }
            return false
        }
        return true
    }

    package mutating func beginEncoding(_ channel: LeaseChannel) -> FrameTicket? {
        guard streamAllowed(channel), let feed = grants[channel.generation]?.feed,
            let view = feed.projection, let stream = feed.stream, !feed.gap,
            feed.frames.count < LeaseFeed.frameLimit
        else { return nil }
        let ticket = FrameTicket(id: Witness())
        let event = LeaseEvent(cursor: LeaseCursor(stream: stream, sequence: feed.sequence), projection: view)
        grants[channel.generation]?.feed.frames.append(LeaseFeed.Frame(ticket: ticket, event: event))
        return ticket
    }

    // An internal encoding of the authorized model revisions exercises byte
    // accounting, including partial sends. It makes no transport commitments.
    package mutating func finishEncoding(_ channel: LeaseChannel, ticket: FrameTicket) -> Bool {
        guard streamAllowed(channel), let feed = grants[channel.generation]?.feed, !feed.gap,
            let index = feed.frames.firstIndex(where: { $0.ticket.id === ticket.id }),
            feed.frames[index].bytes == nil, retained(channel, cursor: feed.frames[index].event.cursor)
        else { return false }
        let event = feed.frames[index].event
        var bytes = Array("\(event.cursor.sequence)\n".utf8)
        for row in event.projection.rows {
            bytes.append(
                contentsOf: "\(row.target.id.generation) \(row.target.birth) \(row.modelRevision)\n".utf8)
        }
        // 1,024 rows × 63 bytes at most, plus one 21-byte header.
        guard bytes.count <= 65_536 else { return false }
        grants[channel.generation]?.feed.frames[index].bytes = bytes
        return true
    }

    // The head must finish before the next frame can start, including when
    // callbacks return in reverse order. Losing a channel abandons its suffix.
    package mutating func send(_ channel: LeaseChannel, ticket: FrameTicket, limit: Int) -> [UInt8]? {
        guard streamAllowed(channel), limit > 0,
            let head = grants[channel.generation]?.feed.frames.first,
            head.ticket.id === ticket.id, let bytes = head.bytes,
            retained(channel, cursor: head.event.cursor)
        else { return nil }
        let end = head.offset + min(limit, bytes.count - head.offset)
        if end == bytes.count {
            grants[channel.generation]?.feed.frames.removeFirst()
        } else {
            grants[channel.generation]?.feed.frames[0].offset = end
        }
        return Array(bytes[head.offset..<end])
    }

    // A single text node, no scripts or nested content. The simulation advances
    // one tick per 100 ms. Repeated updates in a tick do not replace the view.
    @discardableResult
    package mutating func updateWidget(_ channel: LeaseChannel, text: String) -> Bool {
        guard allows(channel, .widget), (1...16_384).contains(text.utf8.count),
            grants[channel.generation]?.lastUpdate != now
        else { return false }
        grants[channel.generation]?.lastUpdate = now
        grants[channel.generation]?.widget = text
        return true
    }

    package func widget(_ channel: LeaseChannel) -> String? {
        guard allows(channel, .widget) else { return nil }
        return grants[channel.generation]?.widget
    }

    package var pendingFrames: Int {
        grants.values.reduce(0) { $0 + $1.feed.frames.count }
    }

    package var queuedBytes: Int {
        grants.values.reduce(0) { total, grant in
            total + grant.feed.frames.reduce(0) { $0 + (($1.bytes?.count ?? 0) - $1.offset) }
        }
    }
}
