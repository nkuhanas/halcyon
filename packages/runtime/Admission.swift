import DesktopCore
import LocalSystem

// Owned by a single execution lane. Each reservation covers both an operation and its
// eventual terminal outcome. A full client socket never returns capacity prematurely.
package struct Admission {
    package static let width = 32
    package static let streams = 104
    package static let waitingLimit = 24
    package static let longLivedLimit = 120
    package static let perPrincipal = 8
    package struct Ticket: Sendable, Equatable {
        package let id: UInt64
        package let principal: PrincipalID
        package let stream: Bool
        fileprivate let waits: Bool
        package let received: Tick
        fileprivate let cost: Int
        package let intent: UInt64?
    }
    private enum Phase { case queued, running, terminal }
    private struct Reservation {
        let ticket: Ticket
        var phase: Phase = .queued
    }
    private struct Lane {
        var owned = 0
        var waiting = 0
        var fifo: [Ticket] = []
        var credit = 0
    }
    private var lanes: [PrincipalID: Lane] = [:]
    private var ready: [PrincipalID] = []
    private var reserved: [UInt64: Reservation] = [:]
    private var serial: UInt64 = 0
    package private(set) var queued = 0
    package private(set) var activeStreams = 0
    package private(set) var waiting = 0
    package private(set) var totals = Accounting()
    package init() {}
    package var held: Int { reserved.count }
    package func oldest(at now: Tick) -> Tick {
        guard let start = ready.compactMap({ lanes[$0]?.fifo.first?.received }).min() else { return 0 }
        return now >= start ? now - start : 0
    }
    package func isTerminal(_ ticket: Ticket) -> Bool { reserved[ticket.id]?.phase == .terminal }

    package mutating func offer(
        _ principal: PrincipalID, cost: Int = 1, stream: Bool = false, waits: Bool = false,
        intent: UInt64? = nil, capacity: Bool = true, at now: Tick
    ) -> Ticket? {
        totals.offered += 1
        // Keep eight ordinary slots for cached reads even if every fresh read is stalled.
        guard capacity, (1...4).contains(cost), queued < Self.width,
            !(stream && waits), !(stream || waits) || activeStreams + waiting < Self.longLivedLimit,
            !waits || (waiting < Self.waitingLimit && (lanes[principal]?.waiting ?? 0) < 6),
            stream ? activeStreams < Self.streams : held - activeStreams < Self.width,
            (lanes[principal]?.owned ?? 0) < Self.perPrincipal
        else {
            totals.rejected += 1
            return nil
        }
        serial += 1
        let ticket = Ticket(
            id: serial, principal: principal, stream: stream, waits: waits, received: now,
            cost: cost, intent: intent)
        reserved[serial] = Reservation(ticket: ticket)
        if stream { activeStreams += 1 }
        if lanes[principal]?.fifo.isEmpty != false { ready.append(principal) }
        lanes[principal, default: Lane()].owned += 1
        if waits {
            waiting += 1
            lanes[principal]?.waiting += 1
        }
        lanes[principal]?.fifo.append(ticket)
        queued += 1
        totals.admitted += 1
        totals.unresolved += 1
        totals.peak = max(totals.peak, held)
        totals.peakQueued = max(totals.peakQueued, queued)
        return ticket
    }

    // One credit per visit. Expensive projections cost four visits at most.
    // Empty lanes forfeit saved credit. Cancellations remove queue nodes directly.
    package mutating func take() -> Ticket? {
        while !ready.isEmpty {
            let owner = ready.removeFirst()
            let first = lanes[owner]!.fifo[0]
            lanes[owner]!.credit += 1
            if lanes[owner]!.credit < first.cost {
                ready.append(owner)
                continue
            }
            lanes[owner]!.credit = 0
            lanes[owner]!.fifo.removeFirst()
            if !lanes[owner]!.fifo.isEmpty { ready.append(owner) }
            queued -= 1
            reserved[first.id]!.phase = .running
            return first
        }
        return nil
    }

    @discardableResult package mutating func finish(_ ticket: Ticket, cancelled: Bool = false) -> Bool {
        guard let item = reserved[ticket.id], item.ticket == ticket, item.phase != .terminal else {
            return false
        }
        if item.phase == .queued {
            guard cancelled else { return false }
            let owner = ticket.principal
            // If we remove the head, do not pass its partial credit to the next job.
            if lanes[owner]?.fifo.first == ticket { lanes[owner]?.credit = 0 }
            lanes[owner]?.fifo.removeAll { $0.id == ticket.id }
            if lanes[owner]?.fifo.isEmpty == true { ready.removeAll { $0 == owner } }
            queued -= 1
        }
        reserved[ticket.id]?.phase = .terminal
        totals.unresolved -= 1
        totals.terminal += 1
        if cancelled { totals.cancelled += 1 } else { totals.completed += 1 }
        return true
    }

    @discardableResult package mutating func release(_ ticket: Ticket, delivered: Bool) -> Bool {
        guard let item = reserved[ticket.id], item.ticket == ticket, item.phase == .terminal else {
            return false
        }
        reserved[ticket.id] = nil
        totals.terminal -= 1
        if !delivered { totals.undelivered += 1 }
        if ticket.stream { activeStreams -= 1 }
        if ticket.waits {
            waiting -= 1
            lanes[ticket.principal]?.waiting -= 1
        }
        lanes[ticket.principal]?.owned -= 1
        if lanes[ticket.principal]?.owned == 0 { lanes[ticket.principal] = nil }
        return true
    }
}
