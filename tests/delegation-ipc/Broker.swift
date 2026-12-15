import Darwin
import Delegation
import DesktopCore
import Foundation
import LocalSystem
import OfflineDesktop
import OfflineMetrics

// Only this event loop mutates the synthetic session. Owner control has its
// own authenticated stream, never queued behind an agent write. Credentials
// and pending bytes are owned by the connection, never a recycled descriptor.
final class Broker {
    let incarnation = UUID()
    var session = DesktopSession()
    var attempt: UInt64 = 0
    var metrics = Measurements()
    var cacheEnabled = true
    private let checks: PeerChecks
    private var peers: [UUID: Peer] = [:]
    private var lateSends = 0
    private var lastOwner = monotonic()

    init() throws { checks = try PeerChecks() }

    private func remove(_ id: UUID) throws {
        guard let peer = peers.removeValue(forKey: id) else { return }
        if peer.partial { metrics.droppedSuffixes += 1 }
        peer.socket.closeNow()
        guard let grant = peer.enrollment, session.broker.active(grant.channel) else { return }
        if grant.seat == .primary {
            try session.revoke(disconnected: true)
        } else {
            _ = session.withBroker { $0.revoke(grant.channel, reason: .disconnected) }
        }
    }

    private func sweep() throws {
        let now = monotonic()
        for (id, peer) in peers {
            if let grant = peer.enrollment, !live(grant) {
                try remove(id)
                continue
            }
            if peer.enrollment?.redeemed != true && now - peer.opened >= timeout { try remove(id) }
        }
    }

    private func status() -> Audit {
        let scene = session.scene
        let primary = scene.displays.first
        let frames = primary?.windows.flatMap { [$0.frame.x, $0.frame.y, $0.frame.width, $0.frame.height] } ?? []
        return Audit(
            tick: scene.tick, delivered: scene.inputs.delivered,
            primaryInputs: primary?.windows.first { $0.id == 1 }?.inputs ?? 0,
            slot: scene.selectedSlot, selected: scene.selectedWindow, geometry: frames,
            active: session.activeLease, widget: scene.lease.widget != nil,
            complete: session.platform.completeMembership && session.readback == session.platform.confirmed,
            confirmedWrites: session.platformWrites,
            receipts: session.broker.receipts.map { $0.status.rawValue },
            unresolved: session.broker.totals.unresolved, reservations: session.broker.reservations,
            quarantine: session.broker.quarantined, connections: peers.count,
            heldFrames: peers.values.filter(\.held).count, blockedWriters: peers.values.filter(\.blocked).count,
            droppedSuffixes: metrics.droppedSuffixes, lateSends: lateSends)
    }

    private func apply(_ request: OwnerRequest, sent: UInt64) throws -> OwnerReply {
        switch request {
        case .prepare(let connection, let pid, let seat):
            guard let peer = peers[connection] else { return .denied }
            do { return .binding(try prepare(peer, pid: pid, seat: seat)) } catch { return .denied }
        case .install(let permit):
            guard let grant = peers[permit.binding.connection]?.enrollment,
                live(grant), grant.install(permit)
            else { return .denied }
            return .ok
        case .step: session.send(.next)
        case .input: session.send(.ownerInput)
        case .revoke:
            guard session.activeLease else { return .denied }
            let trigger = sampleTime()
            var fence: UInt64 = 0
            try session.revoke { fence = sampleTime() }
            try sweep()
            let cleaned = sampleTime()
            try expect(fence >= trigger && session.broker.reservations == 0, "unfenced release")
            if sent <= trigger { metrics.add("ownerSendToFence", fence - sent) }
            metrics.add("revokeToFence", fence - trigger)
            metrics.add("fenceToCleanup", cleaned - fence)
        case .disconnect(let id): try remove(id)
        case .recover: session.send(.run(.recover))
        case .secondary: session.send(.run(.secondary))
        case .lateCallback: session.lateCallback()
        case .suppressModelReadback:
            guard let grant = peers.values.compactMap(\.enrollment).first(where: {
                $0.seat == .primary && $0.redeemed && live($0)
            }) else { return .denied }
            grant.suppressReadback = true
        case .holdOutput(let id):
            guard let peer = peers[id], peer.enrollment?.redeemed == true else { return .denied }
            peer.holdNext = true
        case .status: return .status(status())
        case .sample: return .sample(TaskSample.read())
        case .disableCache:
            guard peers.isEmpty else { return .denied }
            cacheEnabled = false
        case .resetMetrics: metrics = Measurements()
        case .report:
            let totals = session.broker.totals
            return .report(
                Summary(
                    times: metrics.times.mapValues(Distribution.init), highWaterBytes: metrics.highWaterBytes,
                    highWaterPeers: metrics.highWaterPeers, droppedSuffixes: metrics.droppedSuffixes,
                    cacheHits: metrics.cacheHits, skippedSamples: metrics.skippedSamples,
                    offered: totals.offered, admitted: totals.admitted, denied: totals.denied,
                    duplicate: totals.duplicate, verified: totals.verified, cancelled: totals.cancelled,
                    unknown: totals.unknown, unresolved: totals.unresolved))
        case .shutdown: break
        case .crash: _exit(0)
        }
        return .ok
    }

    private func service(_ peer: Peer, _ readiness: Int16) throws {
        if readiness & ended != 0 { throw Reason.disconnected }
        if readiness & readable != 0, let frame = try peer.read(AgentFrame.self) {
            guard frame.number == peer.next && peer.next < .max else { throw Reason.protocolError }
            peer.next += 1
            let accepted = sampleTime()
            if frame.sent <= accepted {
                // Includes client encoding, socket residence and ingress decode.
                metrics.add("requestToDequeue", accepted - frame.sent)
                if peer.enrollment?.seat == .primary {
                    metrics.add("primaryRequestToDequeue", accepted - frame.sent)
                }
            }
            if case .projection = frame.request {
                try queueProjection(peer)
            } else {
                let result: Answer
                do { result = try answer(peer, request: frame.request) } catch let failure as Problem {
                    throw failure
                } catch { result = .denied }
                if case .redeem = frame.request, result == .accepted {
                    metrics.add("enrollmentAdmission", sampleTime() - accepted)
                }
                if case .queueResize = frame.request, case .receipt(_, "queued") = result, frame.sent <= accepted {
                    metrics.add("sendToAdmission", sampleTime() - frame.sent)
                }
                try peer.queue(result)
            }
            metrics.highWaterBytes = max(metrics.highWaterBytes, peer.bytes)
        }
        if readiness & writable != 0 {
            if let grant = peer.enrollment {
                guard live(grant) else { throw Reason.unauthorized }
                if let view = peer.queuedView, view != session.broker.projection(grant.channel) {
                    throw Reason.staleCursor
                }
            }
            if let elapsed = try peer.flush() { metrics.add("responseToKernel", elapsed) }
            if let grant = peer.enrollment, !session.broker.active(grant.channel) {
                lateSends += 1
                throw Problem("send after the grant fence")
            }
        }
    }

    // A blocked agent or partial frame cannot delay the owner beyond one
    // bounded turn per ready peer. This loop never awaits an agent send.
    private func run(owner: Peer, listener: Socket, identity: PeerIdentity) throws {
        defer { for id in peers.keys { try? remove(id) } }
        owner.process = getppid()
        while true {
            let ids = Array(peers.keys)
            var fds = [
                watches(owner.socket.fd, owner.interest),
                watches(checks.ready.fd), watches(listener.fd),
            ]
            var cutoff = lastOwner + timeout
            for id in ids {
                guard let peer = peers[id] else { throw Problem("missing connection") }
                fds.append(watches(peer.socket.fd, peer.interest))
                if peer.enrollment?.redeemed != true { cutoff = min(cutoff, peer.opened + timeout) }
                if peer.buffered { cutoff = 0 }
            }
            _ = try waitFor(&fds, until: cutoff)
            guard monotonic() < lastOwner + timeout else { throw Reason.timeout }
            if fds[0].revents & ended != 0 { return }
            if fds[0].revents & readable != 0, let frame = try owner.read(OwnerFrame.self) {
                lastOwner = monotonic()
                if case .shutdown = frame.request { return }
                let accepted = sampleTime()
                if frame.sent <= accepted { metrics.add("ownerSendToDequeue", accepted - frame.sent) }
                try owner.queue(apply(frame.request, sent: frame.sent))
            }
            if fds[0].revents & writable != 0 { _ = try owner.flush() }
            try sweep()
            if fds[1].revents & readable != 0 {
                for result in try checks.take() {
                    guard let peer = peers[result.id] else { continue }
                    guard let pid = result.process else {
                        try remove(peer.id)
                        continue
                    }
                    peer.process = pid
                    metrics.add("peerAuthentication", sampleTime() - peer.checkedAt)
                    try peer.queue(Answer.connected(peer.id))
                }
            }
            if fds[2].revents & readable != 0 {
                let fd = Darwin.accept(listener.fd, nil, nil)
                if fd >= 0 {
                    if peers.count >= PeerChecks.limit {
                        Darwin.close(fd)
                    } else {
                        let peer = try Peer(Socket(fd))
                        do {
                            try checks.start(peer, checking: identity)
                            peers[peer.id] = peer
                            metrics.highWaterPeers = max(metrics.highWaterPeers, peers.count)
                        } catch { peer.socket.closeNow() }
                    }
                }
            }
            for (index, id) in ids.enumerated() {
                guard let peer = peers[id] else { continue }
                let flags = fds[index + 3].revents | (peer.buffered ? readable : 0)
                guard flags != 0 else { continue }
                do { try service(peer, flags) } catch let failure as Problem { throw failure } catch {
                    try remove(id)
                }
            }
        }
    }

    func start(_ boot: Wire) throws {
        let config = try boot.receive(Boot.self)
        let directory = try Directory(isolated: config.namespace)
        try expect(try directory.claim(), "test namespace busy")
        let listener = try directory.listen()
        defer { directory.removeEndpoint() }
        try boot.send(true)
        let deadline = monotonic() + timeout
        while monotonic() < deadline {
            var fds = [watches(listener.fd)]
            guard try waitFor(&fds, until: deadline) > 0 else { break }
            let fd = Darwin.accept(listener.fd, nil, nil)
            if fd < 0 { continue }
            let socket = try Socket(fd)
            guard (try? directory.identity.check(socket.fd, expectedParent: getppid())) != nil else { continue }
            let owner = Wire(socket)
            try expect(try owner.receive(UUID.self) == config.secret, "wrong owner")
            try owner.send(true)
            lastOwner = monotonic()
            return try run(owner: Peer(socket), listener: listener, identity: directory.identity)
        }
        throw Reason.timeout
    }
}
