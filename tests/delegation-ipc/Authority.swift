import Darwin
import Delegation
import DesktopCore
import Foundation
import LocalSystem
import OfflineDesktop

// A successful code check identifies the process, never the agent. Only
// the owner channel can prepare and install one grant on an exact connection.
final class Enrollment {
    let seat: Seat
    let binding: Binding
    let channel: LeaseChannel
    let scope: LeaseScope
    private var secret: UUID?
    private(set) var redeemed = false
    var cursor: (UUID, LeaseCursor)?
    var suppressReadback = false
    // One authorized snapshot per connection. Nothing is shared across
    // principals, re-enrollments or a changed scoped projection.
    var cache: (view: LeaseProjection, bytes: Data)?
    private var handles: [(UUID, UInt64)] = []

    init(_ seat: Seat, _ binding: Binding, _ channel: LeaseChannel, _ scope: LeaseScope) {
        self.seat = seat
        self.binding = binding
        self.channel = channel
        self.scope = scope
    }

    func install(_ permit: Permit) -> Bool {
        guard !redeemed, secret == nil, permit.binding == binding else { return false }
        secret = permit.nonce
        return true
    }

    func redeem(_ permit: Permit) -> Bool {
        guard !redeemed, permit.binding == binding, secret == permit.nonce else { return false }
        secret = nil
        redeemed = true
        return true
    }

    func track(_ id: UInt64, in broker: DelegationBroker) -> UUID {
        // Bounded by the terminal ring plus the independent in-flight
        // reservations. Eviction follows settlement order, never issue order.
        if handles.count >= DelegationBroker.retryLimit {
            handles.removeAll { !broker.retainsReceipt(channel, id: $0.1) }
        }
        let handle = UUID()
        handles.append((handle, id))
        return handle
    }

    func find(_ handle: UUID) -> UInt64? { handles.first { $0.0 == handle }?.1 }
}

extension Broker {
    func live(_ grant: Enrollment) -> Bool {
        guard session.broker.active(grant.channel) else { return false }
        if grant.seat == .primary {
            guard let (lease, scope) = try? session.requireLease(),
                lease.generation == grant.channel.generation, scope == grant.scope
            else { return false }
        }
        return true
    }

    // Readers model other projects with disjoint synthetic resources. They do
    // not need another layout engine, grant authority or desktop state owner.
    private func reader(_ index: Int) throws -> (LeaseChannel, LeaseScope) {
        guard (1...12).contains(index), session.tick < DesktopSession.duration else { throw Reason.unauthorized }
        let n = UInt64(index)
        let login = session.state.version.session
        let windows = Set(
            (1...readerRows(index)).map { row in
                LeaseWindow(
                    id: WindowID(session: login, epoch: 1, generation: n * 1000 + UInt64(row)),
                    birth: 3, pid: 1000 + n)
            })
        let scope = LeaseScope(
            allocation: n + 10_000, display: DisplayID(session: login, epoch: 1, generation: n + 10_000),
            workspace: SpaceID("agent.reader.\(index)"), workspaceGeneration: 1, windows: windows)
        attempt += 1
        let serial = attempt
        let channel = try session.withBroker { broker -> LeaseChannel in
            let subject = broker.issueIdentity(
                principal: PrincipalID("B\(index)"), project: "Reader", task: "Read",
                attempt: serial, session: SessionID("B.\(serial)"))
            guard
                let channel = broker.enroll(
                    identity: subject, scope: scope, expires: 120, allowed: [.read, .observe, .receipt, .cancel])
            else { throw Reason.unauthorized }
            let models = Dictionary(uniqueKeysWithValues: windows.map { ($0, UInt64(1)) })
            guard broker.publish(channel, current: scope, models: models) else { throw Reason.unavailable }
            return channel
        }
        return (channel, scope)
    }

    func prepare(_ peer: Peer, pid: pid_t, seat: Seat) throws -> Binding {
        guard pid > 1, pid == peer.process, peer.enrollment == nil else { throw Reason.unauthorized }
        let channel: LeaseChannel
        let scope: LeaseScope
        switch seat {
        case .primary:
            guard !session.activeLease else { throw Reason.busy }
            session.send(.run(.allocate))
            (channel, scope) = try session.requireLease()
        case .reader(let index): (channel, scope) = try reader(index)
        }
        guard let identity = session.broker.subject(of: channel) else { throw Reason.unauthorized }
        let binding = Binding(
            broker: incarnation, connection: peer.id, login: identity.login.rawValue,
            principal: identity.principal.rawValue, project: identity.project, task: identity.task,
            session: identity.session.rawValue, attempt: identity.attempt, grant: channel.generation,
            expires: channel.expires, allocation: scope.allocation, attachment: scope.display.generation,
            epoch: scope.display.epoch, workspaceGeneration: scope.workspaceGeneration,
            workspace: scope.workspace.rawValue,
            windows: scope.windows.map {
                Binding.Window(generation: $0.id.generation, pid: $0.pid, birth: $0.birth)
            }.sorted { $0.generation < $1.generation })
        peer.enrollment = Enrollment(seat, binding, channel, scope)
        return binding
    }

    private func rows(_ view: LeaseProjection) -> [Row] {
        view.rows.map { Row(window: $0.target.id.generation, revision: $0.modelRevision) }
    }

    private func receipt(_ grant: Enrollment, _ handle: UUID) -> Answer {
        guard let id = grant.find(handle),
            let result = session.withBroker({ $0.lookup(grant.channel, id: id) })
        else { return .denied }
        return .receipt(handle, status: result.status.rawValue)
    }

    func queueProjection(_ peer: Peer) throws {
        guard let grant = peer.enrollment, grant.redeemed, live(grant),
            let view = session.broker.projection(grant.channel)
        else { return try peer.queue(Answer.denied) }
        if let cache = grant.cache, cache.view == view {
            metrics.cacheHits += 1
            try peer.queue(bytes: cache.bytes)
        } else {
            let bytes = try encode(Answer.rows(rows(view), cursor: nil))
            if cacheEnabled { grant.cache = (view, bytes) }
            try peer.queue(bytes: bytes)
        }
        peer.queuedView = view
    }

    func answer(_ peer: Peer, request: AgentRequest) throws -> Answer {
        guard let grant = peer.enrollment, live(grant) else { return .denied }
        if case .redeem(let proof) = request { return grant.redeem(proof) ? .accepted : .denied }
        guard grant.redeemed else { return .denied }
        let channel = grant.channel
        switch request {
        case .redeem: return .denied
        case .projection: throw Problem("projection bypassed the scoped encoder")
        case .subscribe:
            guard let seed = session.withBroker({ $0.subscribe(channel) }) else { return .denied }
            let handle = UUID()
            grant.cursor = (handle, seed.cursor)
            peer.queuedView = seed.projection
            return .rows(rows(seed.projection), cursor: handle)
        case .replay(let handle):
            guard let (owned, cursor) = grant.cursor, owned == handle else { return .denied }
            switch session.withBroker({ $0.replay(channel, after: cursor) }) {
            case .denied: return .denied
            case .gap: return .gap
            case .changes(let events):
                guard let last = events.last else { return .changes([], resume: handle) }
                let next = UUID()
                grant.cursor = (next, last.cursor)
                peer.queuedView = last.projection
                return .changes(events.map { rows($0.projection) }, resume: next)
            }
        case .lookup(let handle): return receipt(grant, handle)
        case .cancel(let handle):
            guard let id = grant.find(handle), session.cancelHeld(channel: channel, id: id) else { return .denied }
            return receipt(grant, handle)
        case .widget(let text):
            return session.withBroker { $0.updateWidget(channel, text: text) } ? .accepted : .denied
        case .global(let attempted):
            guard let action = LeaseAction(rawValue: attempted.rawValue) else { return .denied }
            let revision = session.state.version.revision
            let result = session.withBroker {
                $0.offer(
                    channel, key: 1, intent: .request(action), targets: grant.scope.windows, revision: revision)
            }
            try expect(result == .denied(.attention), "unexpected global admission")
            return .denied
        case .arrange, .increment, .queueResize:
            guard grant.seat == .primary else { return .denied }
            let before = session.broker.totals.admitted
            let start = sampleTime()
            switch request {
            case .arrange: session.send(.run(.agentArrange))
            case .increment:
                let suppress = grant.suppressReadback
                grant.suppressReadback = false
                try session.agentModel(suppressReadback: suppress)
            case .queueResize: try session.secondLayout(hold: true)
            default: return .denied
            }
            guard session.broker.totals.admitted == before + 1,
                let id = session.broker.latestOperation(channel)
            else { return .denied }
            let duration = sampleTime() - start
            switch request {
            case .queueResize: metrics.add("planAndAdmit", duration)
            case .arrange: metrics.add("planAdmitIssueVerify", duration)
            default: break
            }
            return receipt(grant, grant.track(id, in: session.broker))
        }
    }
}
