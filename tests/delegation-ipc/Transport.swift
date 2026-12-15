import Darwin
import Delegation
import DesktopCore
import Dispatch
import Foundation
import LocalSystem
import Synchronization

// Signature and audit-token checks can involve the Security service. Duplicate
// the descriptor for a bounded authentication lane. Complete against the
// connection UUID rather than a descriptor that may already have been reused.
final class PeerChecks {
    struct Result: Sendable {
        let id: UUID
        let process: pid_t?
    }

    static let limit = 16
    private let lane = DispatchQueue(label: "halcyon.test.peer")
    private final class Mailbox: Sendable { let results = Mutex<[Result]>([]) }
    private let finished = Mailbox()
    private let signal: Socket
    let ready: Socket
    private var count = 0

    init() throws {
        (ready, signal) = try Socket.pair()
    }

    func start(_ peer: Peer, checking identity: PeerIdentity) throws {
        guard count < Self.limit else { throw Reason.resourceLimit }
        let socket = dup(peer.socket.fd)
        guard socket >= 0 else { throw Reason.resourceLimit }
        let notify = dup(signal.fd)
        guard notify >= 0 else {
            close(socket)
            throw Reason.resourceLimit
        }
        count += 1
        lane.async { [finished, id = peer.id] in
            defer {
                close(socket)
                close(notify)
            }
            var pid: pid_t = -1
            var size = socklen_t(MemoryLayout.size(ofValue: pid))
            let ok =
                getsockopt(socket, SOL_LOCAL, LOCAL_PEERPID, &pid, &size) == 0
                && size == MemoryLayout.size(ofValue: pid)
                && (try? identity.check(socket, expectedParent: pid)) != nil
            finished.results.withLock { $0.append(Result(id: id, process: ok ? pid : nil)) }
            var byte: UInt8 = 1
            while Darwin.send(notify, &byte, 1, 0) < 0 && errno == EINTR {}
        }
    }

    func take() throws -> [Result] {
        _ = try ready.read()
        let values = finished.results.withLock { list in
            defer { list.removeAll(keepingCapacity: true) }
            return list
        }
        count -= values.count
        return values
    }
}

final class Peer {
    let id = UUID()
    let opened = monotonic()
    let checkedAt = sampleTime()
    let socket: Socket
    var process: pid_t?
    var enrollment: Enrollment?
    var queuedView: LeaseProjection?
    var next: UInt64 = 1
    // One bounded request and one response. Backpressure stops reads for
    // only this client. Keep fragments tied to the original grant.
    private var input = Frames(limit: frameLimit)
    private var waiting: Data?
    var buffered: Bool { waiting != nil && interest == readable }
    private var output: Data?
    private var offset = 0
    private var queuedAt: UInt64 = 0
    var holdNext = false
    var blocked: Bool {
        guard output != nil && !held else { return false }
        var entry = watches(socket.fd, writable)
        return poll(&entry, 1, 0) == 0
    }
    var held: Bool { holdNext && offset > 0 }
    var partial: Bool { offset > 0 }
    var bytes: Int { (output?.count ?? 0) + (waiting?.count ?? 0) + input.held }
    var interest: Int16 {
        if held || process == nil { return 0 }
        return output == nil ? readable : writable
    }

    init(_ socket: Socket) throws {
        self.socket = socket
        // Smaller than a reader projection to exercise real nonblocking sends.
        var size: Int32 = 2048
        guard
            setsockopt(
                socket.fd, SOL_SOCKET, SO_SNDBUF, &size,
                socklen_t(MemoryLayout.size(ofValue: size))) == 0
        else { throw Reason.unavailable }
    }

    func read<T: Decodable>(_ type: T.Type) throws -> T? {
        guard output == nil else { throw Reason.busy }
        // Admit one request at a time, even when a single read contains
        // a burst. A cached successor cannot run before the previous reply.
        let frame: Data
        if let waiting {
            frame = waiting
        } else {
            guard let bytes = try socket.read() else { return nil }
            try input.append(bytes)
            guard let next = try input.pop() else { return nil }
            frame = next
        }
        waiting = try input.pop()
        return try JSONDecoder().decode(type, from: frame)
    }

    func queue<T: Encodable>(_ value: T) throws {
        try queue(bytes: encode(value))
    }

    func queue(bytes: Data) throws {
        guard output == nil, bytes.count <= frameLimit + 4 else { throw Reason.busy }
        output = bytes
        queuedAt = sampleTime()
    }

    func flush() throws -> UInt64? {
        guard let output, !held else { throw Reason.protocolError }
        // A deterministic one-byte split complements the genuine kernel
        // backpressure test. No payload suffix crosses an intervening fence.
        let fragment = holdNext ? Data(output.prefix(1)) : output
        let count = try socket.send(fragment, from: offset)
        offset += count
        guard offset == output.count else { return nil }
        let elapsed = sampleTime() - queuedAt
        self.output = nil
        queuedView = nil
        offset = 0
        return elapsed
    }
}
