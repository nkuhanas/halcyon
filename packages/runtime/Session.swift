import Darwin
import DesktopCore
import Foundation
import LocalSystem

// The calling lane owns this object, the reducer and all live descriptors exclusively.
// A future application can run the same composition on a dedicated thread.
package final class ObservationSession {
    package static let maxConnections = 128
    package static let outputCeiling = 16 * 1024 * 1024
    private let control: SessionControl
    private let clock: any ObservationClock
    private let feed: Feed
    private var queue = Admission()
    private var cache = ProjectionCache()
    private var clients: [UInt64: Channel] = [:]
    private var order: [UInt64] = []
    private var serviceIndex = 0
    private var nextIngress: UInt64 = 0
    private var streamsFirst = false
    private var leases = 0
    private var leaseOwners: [PrincipalID: Int] = [:]
    private var pendingChecks = 0
    private var nextConnection: UInt64 = 0
    private var byTicket: [UInt64: UInt64] = [:]
    private var revoked: Set<PrincipalID> = []

    package init(
        policy: DesktopPolicy, control: SessionControl, clock: any ObservationClock = SystemClock(),
        makePort: @escaping () throws -> sending any ObservationPort
    ) {
        self.control = control
        self.clock = clock
        feed = Feed(policy: policy, wake: { control.notify() }, makePort: makePort)
    }

    private func stats(at now: Tick) -> Health {
        var h = feed.health
        h.connections = clients.count
        h.leases = leases
        h.watches = queue.activeStreams
        h.operations = queue.totals
        h.waitingReservations = queue.waiting
        h.projectionHits = cache.hits
        h.projectionBuilds = cache.builds
        h.oldestQueuedNs = queue.oldest(at: now)
        return h
    }
    private func remove(_ c: Channel, delivered: Bool = false) {
        guard clients.removeValue(forKey: c.id) != nil else { return }
        order.removeAll { $0 == c.id }
        if c.leased, let principal = c.principal {
            leases -= 1
            leaseOwners[principal, default: 1] -= 1
            if leaseOwners[principal] == 0 { leaseOwners[principal] = nil }
        }
        settle(c, delivered: delivered)
        c.socket.closeNow()
    }
    private func settle(_ c: Channel, delivered: Bool) {
        if let t = c.ticket {
            if !queue.isTerminal(t) { queue.finish(t, cancelled: true) }
            queue.release(t, delivered: delivered)
            byTicket[t.id] = nil
        }
        feed.health.bufferedBytes -= c.output.count
    }
    private func shutdown() {
        for id in order { if let c = clients[id] { remove(c) } }
        feed.stop(at: clock.now())
    }
    private func processControl() throws -> Bool {
        let mail = try control.consume()
        if mail.stop { return false }
        if mail.reset {
            feed.health.revocations += 1
            for id in order { if let c = clients[id] { remove(c) } }
        }
        if mail.revoked != revoked {
            revoked = mail.revoked
            for id in order {
                if let c = clients[id], let principal = c.principal, revoked.contains(principal) {
                    remove(c)
                }
            }
        }
        for result in mail.decisions {
            pendingChecks -= 1
            guard let c = clients[result.connection] else { continue }
            guard let principal = result.principal, !revoked.contains(principal) else {
                feed.health.rejectedPeers += 1
                remove(c)
                continue
            }
            c.principal = principal
            c.authenticated = clock.now()
        }
        return true
    }

    private func acceptSome(_ listener: Socket, peer: PeerIdentity) throws {
        for _ in 0..<8 where pendingChecks < Admission.width {
            let fd = Darwin.accept(listener.fd, nil, nil)
            if fd < 0 {
                if errno == EAGAIN || errno == EINTR || errno == ECONNABORTED { return }
                throw Reason.resourceLimit
            }
            let socket = try Socket(fd)
            guard clients.count < Self.maxConnections else {
                feed.health.refusedConnections += 1
                socket.closeNow()
                continue
            }
            nextConnection += 1
            let id = nextConnection
            let c = Channel(id, socket, at: clock.now())
            try control.authenticate(socket, as: peer, connection: id)
            pendingChecks += 1
            clients[id] = c
            order.append(id)
            feed.health.peakConnections = max(feed.health.peakConnections, clients.count)
        }
    }

    private func receive(_ c: Channel) throws {
        guard let owner = c.principal, let r = try c.ingest() else { return }
        let now = clock.now()
        let long = leases + queue.activeStreams
        let available = long < Admission.streams && long + queue.waiting < Admission.longLivedLimit
        if r.reuse == true && !c.leased && available
            && leaseOwners[owner, default: 0] < Admission.perPrincipal
        {
            c.leased = true
            leases += 1
            leaseOwners[owner, default: 0] += 1
        }
        let capacity =
            (r.reuse != true || c.leased) && (r.action != .watch || available)
            && (!r.fresh || c.leased || long + queue.waiting < Admission.longLivedLimit)
        Trace.point("Receipt", connection: c.id)
        let cost = r.action == .snapshot ? 4 : (r.action == .capabilities || r.action == .health ? 1 : 2)
        guard
            let t = queue.offer(
                owner, cost: cost, stream: r.action == .watch, waits: r.fresh, capacity: capacity, at: now)
        else {
            feed.health.rejectedCapacity += 1
            try post(Reply(r, origin: .cached, error: .busy), to: c, final: true, at: now)
            return
        }
        c.ticket = t
        byTicket[t.id] = c.id
        c.deadline = now + (r.fresh ? 1_800 : 1_000) * ms
        Trace.point("Enqueue", connection: c.id, ticket: t.id)
    }

    private func post(_ reply: Reply, to c: Channel, final: Bool, at now: Tick, view: Data? = nil) throws {
        try c.pack(reply, view: view, final: final, at: now)
        // Reserved by construction. 32 reads, 104 streams and small pre-admission errors.
        feed.health.bufferedBytes += c.output.count
        guard feed.health.bufferedBytes <= Self.outputCeiling else { throw Reason.resourceLimit }
        feed.health.peakBytes = max(feed.health.peakBytes, feed.health.bufferedBytes)
        if c.terminal, let ticket = c.ticket {
            queue.finish(ticket)
            Trace.point("Outcome", connection: c.id, ticket: ticket.id, revision: feed.desk.revision)
        }
    }

    private func dispatch(_ c: Channel, _ t: Admission.Ticket, at now: Tick) throws {
        guard let r = c.request else { throw Reason.protocolError }
        c.dispatched = now
        Trace.point("Admission", connection: c.id, ticket: t.id)
        if r.action == .watch {
            c.stream = Stream(r, session: feed.desk.session, at: now)
            c.deadline = c.stream!.until
        }
        if r.fresh {
            c.waitingFor = feed.completions + 1
            feed.demand()
            return
        }
        if (r.action == .snapshot || r.action == .status || r.action == .watch)
            && feed.desk.quality(at: now) != .verified
        {
            feed.demandIfDue(at: now)
        }
        try respond(c, at: now)
    }

    private func respond(_ c: Channel, at now: Tick, failure: Reason? = nil) throws {
        guard let r = c.request, let t = c.ticket, let dispatch = c.dispatched else {
            throw Reason.protocolError
        }
        let origin: Reply.Origin = c.stream != nil ? .stream : c.waitingFor != nil ? .refreshed : .cached
        c.waitingFor = nil
        let event = c.stream?.next(feed.desk.revision, at: now)
        if c.stream != nil && event == nil { return }
        if event == .change {
            // Notices describe a committed transition. Never backfill its data from a newer snapshot.
            guard let revision = c.stream?.cursor,
                let entry = feed.desk.journal.last(where: { $0.revision == revision })
            else { throw Reason.protocolError }
            var notice = Reply(r, origin: .stream)
            notice.event = .change
            notice.session = feed.desk.session
            notice.cursor = "\(feed.desk.session.rawValue)/\(revision)"
            notice.revision = revision
            notice.epoch = entry.source.epoch
            notice.sequence = entry.source.sequence
            notice.quality = entry.qualityAtPublication
            notice.publishedNs = entry.observedAt
            notice.source = feed.desk.provider
            notice.admission = t.id
            notice.connection = c.id
            notice.journal = [entry]
            try post(notice, to: c, final: false, at: now)
            return
        }
        if event == .gap { feed.health.clientGaps += 1 }
        var diagnostics = stats(at: now)
        if r.action == .health { diagnostics.responder = ProcessUsage.sample() }
        var reply = Trace.stage("Projection") {
            Registry.answer(
                r, desktop: feed.desk, health: diagnostics,
                origin: origin, at: now, event: event, gap: event == .gap ? .staleCursor : nil,
                includeProjection: false)
        }
        if event == .gap || event == .end {
            reply.cursor = nil
            reply.revision = nil
        }
        reply.error = failure
        reply.connection = c.id
        reply.admission = t.id
        reply.queryNumber = c.rounds
        reply.authNs = c.rounds == 1 ? c.authenticated.map { $0 - c.opened } : nil
        reply.admittedNs = dispatch - c.arrived
        reply.queuedNs = dispatch - t.received
        reply.waitingNs = r.fresh ? now - dispatch : 0
        let body = try cache.project(r, from: feed.desk, event: event, at: now)
        reply.servedNs = clock.now() - now
        try post(reply, to: c, final: event == nil || event == .end, at: now, view: body)
    }

    private func send(_ c: Channel) throws {
        guard try c.flush() else { return }
        if c.terminal {
            Trace.point("LastByte", connection: c.id, ticket: c.ticket?.id ?? 0)
            let now = clock.now()
            if c.leased && c.rounds < Client.rounds && now < c.opened + Client.lifetime {
                settle(c, delivered: true)
                c.reset(at: now)
            } else {
                remove(c, delivered: true)
            }
            return
        }
        feed.health.bufferedBytes -= c.output.count
        c.output = Data()
        c.deadline = c.stream!.until
    }
    private func expire(_ now: Tick) {
        for id in order {
            guard let c = clients[id], c.deadline <= now else { continue }
            if c.stream != nil && c.output.isEmpty { continue }
            feed.health.timedOutClients += 1
            if c.waitingFor != nil {
                do { try respond(c, at: now, failure: .timeout) } catch { remove(c) }
            } else {
                remove(c)
            }
        }
    }
    private func drain() {
        let stop = clock.now() + ms / 2
        var budget = Admission.width
        // Alternate the first slice under persistent pressure. A stream cannot starve
        // fresh completions or queued admissions, or vice versa.
        streamsFirst.toggle()
        if streamsFirst && queue.queued > 0 {
            serveDue(stop: stop, limit: 8, budget: &budget)
            if budget < Admission.width && clock.now() >= stop { return }
        }
        while budget > 0, let ticket = queue.take() {
            guard let id = byTicket[ticket.id], let c = clients[id] else {
                queue.finish(ticket, cancelled: true)
                queue.release(ticket, delivered: false)
                continue
            }
            do { try dispatch(c, ticket, at: clock.now()) } catch { remove(c) }
            budget -= 1
            if clock.now() >= stop { return }
        }
        serveDue(stop: stop, limit: budget, budget: &budget)
    }
    private func serveDue(stop: Tick, limit: Int, budget: inout Int) {
        // Round-robin between subscribers even when one projection consumes a turn.
        let floor = max(0, budget - limit)
        for _ in 0..<order.count {
            if budget == floor || order.isEmpty { break }
            serviceIndex %= order.count
            let id = order[serviceIndex]
            serviceIndex += 1
            let now = clock.now()
            guard let c = clients[id], c.due(feed, at: now) else { continue }
            do { try respond(c, at: now) } catch { remove(c) }
            budget -= 1
            if clock.now() >= stop { break }
        }
    }

    private func step(listener: Socket, peer: PeerIdentity) throws -> Bool {
        let now = clock.now()
        feed.advance(at: now)
        expire(clock.now())
        drain()
        var pollers = [
            watches(control.fd), watches(listener.fd, pendingChecks < Admission.width ? readable : 0),
            watches(feed.descriptor ?? -1),
        ]
        let ids = order
        let instant = clock.now()
        var due: Tick? = queue.queued == 0 ? feed.deadline : instant
        for id in ids {
            let c = clients[id]!
            let mask: Int16 = c.principal == nil ? 0 : readable | (c.output.isEmpty ? 0 : writable)
            pollers.append(watches(c.socket.fd, mask))
            let deadline = c.due(feed, at: instant) ? instant : c.deadline
            due = min(deadline, due ?? deadline)
        }
        guard try waitFor(&pollers, until: due) > 0 else { return true }
        let signalled = clock.now()
        if pollers[0].revents != 0, try !processControl() { return false }
        guard pollers[1].revents & ended == 0 else { throw Reason.disconnected }
        if pollers[2].revents != 0 { feed.receive(clock: clock, observing: queue.activeStreams > 0) }
        // Check the login at each client boundary, including ongoing streams after a switch.
        if pollers[1].revents != 0 || pollers.dropFirst(3).contains(where: { $0.revents != 0 }) {
            guard try Login.current() == peer.login else { throw Reason.unauthorized }
        }
        // Complete writes and cancellations first. An unread request occupies at
        // most one bounded socket slot and still has its original deadline.
        for (index, id) in ids.enumerated() {
            let flags = pollers[index + 3].revents
            guard flags != 0, let c = clients[id] else { continue }
            do {
                if flags & ended != 0 { throw Reason.disconnected }
                if flags & readable != 0 {
                    if c.request != nil { try receive(c) } else { c.notice(at: signalled) }
                }
                if flags & writable != 0 { try send(c) }
            } catch {
                if (error as? Reason) == .protocolError { feed.health.malformedClients += 1 }
                remove(c)
            }
        }
        // Fair turns at the socket boundary as well as the admitted-work boundary.
        // Bound header processing before checking control and egress again.
        let first = ids.firstIndex(where: { $0 >= nextIngress }) ?? 0
        let until = clock.now() + ms / 2
        var remaining = 8
        for offset in ids.indices {
            let index = (first + offset) % ids.count
            let id = ids[index]
            guard pollers[index + 3].revents & readable != 0, let c = clients[id],
                c.principal != nil && c.request == nil
            else { continue }
            nextIngress = id + 1
            do { try receive(c) } catch {
                if (error as? Reason) == .protocolError { feed.health.malformedClients += 1 }
                remove(c)
            }
            remaining -= 1
            if remaining == 0 || clock.now() >= until { break }
        }
        if pollers[1].revents & readable != 0 { try acceptSome(listener, peer: peer) }
        return true
    }

    @discardableResult package func run(in directory: Directory, ready: () throws -> Void = {}) throws
        -> Health
    {
        do {
            // Keep the election lock until teardown has finished, including on
            // error. The event loop has already closed all clients before joining.
            defer { withExtendedLifetime(directory) { feed.joinRetirement() } }
            try serve(in: directory, ready: ready)
        }
        Trace.log.info("Observation session stopped")
        return stats(at: clock.now())
    }

    private func serve(in directory: Directory, ready: () throws -> Void) throws {
        let listener = try directory.listen()
        defer {
            listener.closeNow()
            directory.removeEndpoint()
            shutdown()
        }
        try ready()
        Trace.log.info("Observation session ready")
        while try autoreleasepool(invoking: { try step(listener: listener, peer: directory.identity) }) {}
    }
}
