import BarSession
import Darwin
import DesktopProfile
import Foundation
import SuiteModel
import Synchronization

/// A single request per connection. No address, peer ID, operation string
/// or endpoint name comes from configuration. The directory is login-private.
package enum ServicePort: Sendable {
    case machine, clipboard
    var server: RailEndpoint.Peer { self == .machine ? .bar : .input }
    var path: String {
        get throws { try RailEndpoint.directory() + (self == .machine ? "halcyon-power-v1" : "halcyon-copy-v1") }
    }
}

package enum ServicePeer: Sendable {
    case input, settings, bar

    package func allows(_ action: MachineAction) -> Bool {
        switch action {
        case .status: true
        case .keyboardToggle: self == .input
        case .keepAwake, .endHold, .setSleepDisabled, .launch, .restoreNetwork, .refresh, .setLogin: self == .settings
        }
    }

    package func allows(_ action: ClipboardAction) -> Bool {
        switch action {
        case .status: true
        case .files: self == .input
        // The launcher reads previews and restores one item only while it searches with `>`.
        case .history, .restore: self == .settings || self == .bar
        case .clear, .remember, .forget: self == .settings
        case .copy, .launcher: self == .bar
        }
    }
}

package enum LocalFailure: Error { case refused, protocolError, disconnected, timeout }

/// Use a single absolute continuous-clock deadline for fragments, writes,
/// reads and the handoff to the owner. No retry of an unanswered operation.
package struct PacketIO: Sendable {
    package static var now: UInt64 { clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) }
    package static let limit = 131_072
    package let fd: Int32
    package let deadline: UInt64

    package init(_ fd: Int32, deadline: UInt64) { self.fd = fd; self.deadline = deadline }

    private func transfer(_ buffer: UnsafeMutableRawBufferPointer, sending: Bool) throws {
        var offset = 0
        guard let start = buffer.baseAddress else { throw LocalFailure.protocolError }
        while offset < buffer.count {
            let now = Self.now
            guard now < deadline else { throw LocalFailure.timeout }
            let ms = Int32(min(3000, (deadline - now + 999_999) / 1_000_000))
            var event = pollfd(fd: fd, events: Int16(sending ? POLLOUT : POLLIN), revents: 0)
            let result = poll(&event, 1, ms)
            if result < 0 && errno == EINTR { continue }
            guard result != 0 else { throw LocalFailure.timeout }
            guard result > 0, event.revents & event.events != 0 else { throw LocalFailure.disconnected }
            let count = sending ? Darwin.write(fd, start + offset, buffer.count - offset)
                                : Darwin.read(fd, start + offset, buffer.count - offset)
            if count < 0 && (errno == EAGAIN || errno == EINTR) { continue }
            guard count > 0 else { throw LocalFailure.disconnected }
            offset += count
        }
    }

    package func write(_ item: some Encodable) throws {
        var bytes = try JSONEncoder().encode(item)
        guard (1...Self.limit).contains(bytes.count) else { throw LocalFailure.protocolError }
        var n = UInt32(bytes.count).bigEndian
        try withUnsafeMutableBytes(of: &n) { try transfer($0, sending: true) }
        try bytes.withUnsafeMutableBytes { try transfer($0, sending: true) }
    }

    package func read<T: Decodable>(_ type: T.Type) throws -> T {
        var n: UInt32 = 0
        try withUnsafeMutableBytes(of: &n) { try transfer($0, sending: false) }
        let length = Int(UInt32(bigEndian: n))
        guard (1...Self.limit).contains(length) else { throw LocalFailure.protocolError }
        var data = Data(count: length)
        try data.withUnsafeMutableBytes { try transfer($0, sending: false) }
        return try JSONDecoder().decode(type, from: data)
    }
}

package struct Greeting: Codable, Equatable {
    let epoch: UUID
    let revision: String
    let version: Int

    package init(revision: String) {
        epoch = UUID()
        self.revision = revision
        version = 1
    }

    package func accepts(_ echo: Greeting, current: String, deadline: UInt64) -> Bool {
        self == echo && revision == current && PacketIO.now < deadline
    }
}
private struct Request<Action: Codable>: Codable {
    let greeting: Greeting
    let action: Action
}
private struct Reply<Value: Codable>: Codable {
    let epoch: UUID
    let value: Value?
}

package enum ServiceClient {
    /// These are blocking, bounded calls for background lanes only.
    package static func machine(_ action: MachineAction, revision: String) throws -> MachineReading {
        try exchange(.machine, action, revision: revision)
    }
    package static func clipboard(_ action: ClipboardAction, revision: String) throws -> ClipboardReading {
        try exchange(.clipboard, action, revision: revision)
    }

    private static func exchange<Action: Codable, Value: Codable>(_ port: ServicePort, _ action: Action,
                                                                  revision: String) throws -> Value {
        let deadline = PacketIO.now + 2_000_000_000
        let fd = try RailEndpoint.openSocket()
        defer { close(fd) }
        try RailEndpoint.address(port.path) { Darwin.connect(fd, $0, $1) }
        try RailEndpoint.authenticate(fd, expecting: port.server, sameSigner: true)
        let wire = PacketIO(fd, deadline: deadline)
        let hello = try wire.read(Greeting.self)
        guard hello.version == 1 && hello.revision == revision else { throw LocalFailure.refused }
        try wire.write(Request(greeting: hello, action: action))
        let response = try wire.read(Reply<Value>.self)
        guard response.epoch == hello.epoch, let value = response.value else { throw LocalFailure.refused }
        return value
    }
}

private final class Lifetime: Sendable {
    let open = Mutex(true)
    var active: Bool { open.withLock { $0 } }
}

/// Created only by an enrolled, exclusive resident owner. Up to four
/// in-flight clients, including clients stalled during authentication.
@MainActor package final class ServiceHost<Action: Codable & Sendable, Value: Codable & Sendable> {
    package typealias Handler = @Sendable (ServicePeer, Action, UInt64) -> Value?
    private var source: DispatchSourceRead?
    private var lifetime: Lifetime?
    private var address: (String, dev_t, ino_t)?

    package init() {}

    package func listen(_ port: ServicePort, revision: String, handle: @escaping Handler) throws {
        guard source == nil else { throw LocalFailure.refused }
        let name = try port.path
        let fd = try RailEndpoint.openSocket()
        var bound = false
        do {
            var s = stat()
            if lstat(name, &s) == 0 {
                guard s.st_uid == getuid(), s.st_mode & S_IFMT == S_IFSOCK, unlink(name) == 0
                else { throw LocalFailure.refused }
            } else if errno != ENOENT { throw LocalFailure.refused }
            try RailEndpoint.address(name) { Darwin.bind(fd, $0, $1) }
            bound = true
            guard chmod(name, 0o600) == 0, Darwin.listen(fd, 4) == 0, lstat(name, &s) == 0 else {
                throw LocalFailure.refused
            }
            address = (name, s.st_dev, s.st_ino)
        } catch {
            if bound { unlink(name) }
            close(fd)
            throw error
        }

        let listener = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        let live = Lifetime()
        let slots = DispatchSemaphore(value: 4)
        lifetime = live
        source = listener
        listener.setCancelHandler { close(fd) }
        listener.setEventHandler {
            guard live.active else { return }
            let client = Darwin.accept(fd, nil, nil)
            guard client >= 0 else { return }
            do { try RailEndpoint.configure(client) } catch { close(client); return }
            guard slots.wait(timeout: .now()) == .success else { close(client); return }
            let deadline = PacketIO.now + 1_500_000_000
            DispatchQueue.global(qos: .userInitiated).async {
                defer { close(client); slots.signal() }
                do {
                    let role: ServicePeer
                    if (try? RailEndpoint.authenticate(client, expecting: .settings, sameSigner: true)) != nil {
                        role = .settings
                    } else if (try? RailEndpoint.authenticate(client, expecting: .input, sameSigner: true)) != nil {
                        role = .input
                    } else {
                        try RailEndpoint.authenticate(client, expecting: .bar, sameSigner: true)
                        role = .bar
                    }
                    let wire = PacketIO(client, deadline: deadline)
                    let hello = Greeting(revision: revision)
                    try wire.write(hello)
                    let request = try wire.read(Request<Action>.self)
                    guard live.active, request.greeting == hello, PacketIO.now < deadline,
                          try hello.accepts(request.greeting, current: ProfileSnapshot.current().revision,
                                            deadline: deadline), live.active else { return }
                    let result = handle(role, request.action, deadline)
                    if live.active { try wire.write(Reply(epoch: hello.epoch, value: result)) }
                } catch {
                    // Stale clients, malformed messages and disconnects end
                    // this connection. No payload or peer detail is logged.
                }
            }
        }
        listener.resume()
    }

    package func stop() {
        lifetime?.open.withLock { $0 = false }
        lifetime = nil
        source?.cancel()
        source = nil
        if let (name, device, inode) = address {
            var info = stat()
            if lstat(name, &info) == 0, info.st_dev == device, info.st_ino == inode,
               info.st_uid == getuid(), info.st_mode & S_IFMT == S_IFSOCK { unlink(name) }
            address = nil
        }
    }
}
