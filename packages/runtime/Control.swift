import Darwin
import DesktopCore
import Dispatch
import LocalSystem
import Synchronization

// Out-of-band control is deliberately independent of the admission and output queues.
// Only a host that created the observation session has this object.
package final class SessionControl: Sendable {
    struct Decision: Sendable {
        let connection: UInt64
        let principal: PrincipalID?
    }
    struct Mail: Sendable {
        var stop = false
        var reset = false
        var revoked: Set<PrincipalID> = []
        var decisions: [Decision] = []
    }
    private let state = Mutex(Mail())
    private let channels: Mutex<(Socket, Socket)>
    let fd: Int32
    private let authorities = (0..<4).map {
        DispatchQueue(label: "local.halcyon.peer.\($0)", qos: .userInitiated)
    }
    private let generation = Atomic<UInt64>(0)
    package init() throws {
        let (left, right) = try Socket.pair()
        fd = left.fd
        channels = Mutex((left, right))
    }

    package var currentIntent: UInt64 { generation.load(ordering: .acquiring) }
    package func supersede() {
        _ = generation.wrappingAdd(1, ordering: .releasing)
        notify()
    }
    package func stop() {
        state.withLock { $0.stop = true }
        notify()
    }
    // Revoke all existing connections. Every subsequent client must establish a new identity.
    package func revokeConnections() {
        state.withLock { $0.reset = true }
        notify()
    }
    package func revoke(_ id: PrincipalID) {
        state.withLock {
            if $0.revoked.count >= 128 { $0.stop = true } else { $0.revoked.insert(id) }
        }
        notify()
    }
    private func notify() {
        channels.withLock { channel in
            var flag: UInt8 = 1
            while Darwin.send(channel.1.fd, &flag, 1, 0) < 0 && errno == EINTR {}
            // EAGAIN means the read side is already signalled.
        }
    }
    func consume() throws -> Mail {
        _ = try channels.withLock { try $0.0.read() }
        return state.withLock {
            let result = $0
            $0.decisions = []
            $0.reset = false
            return result
        }
    }

    // The owner bounds submitted-but-uncollected checks, even when a client times out.
    // A duplicate prevents the fd number being recycled underneath Security.framework.
    func authenticate(_ socket: Socket, as peer: PeerIdentity, connection id: UInt64) throws {
        let fd = fcntl(socket.fd, F_DUPFD_CLOEXEC, 3)
        guard fd >= 0 else { throw Reason.resourceLimit }
        authorities[Int(id % UInt64(authorities.count))].async { [self] in
            let principal = try? Trace.stage("Authentication") { try peer.check(fd) }
            Darwin.close(fd)
            state.withLock { $0.decisions.append(Decision(connection: id, principal: principal)) }
            notify()
        }
    }
}
