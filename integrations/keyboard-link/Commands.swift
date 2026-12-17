import BarSession
import Darwin
import Foundation

/// One channel, one authenticated process pair, one incarnation. No key
/// positions, F keys, paths, arbitrary arguments or text enter this protocol.
package struct CommandSeat: Codable, Equatable, Sendable {
    package let epoch: UUID
    package let profile: String

    package init(profile: String) {
        epoch = UUID()
        self.profile = profile
    }
}

package struct OwnerCommand: Codable, Sendable {
    package let seat: CommandSeat
    package let sequence, sent: UInt64
    package let route: String
    package let foreground: pid_t

    package init(_ seat: CommandSeat, sequence: UInt64, sent: UInt64, route: String, foreground: pid_t) {
        self.seat = seat
        self.sequence = sequence
        self.sent = sent
        self.route = route
        self.foreground = foreground
    }
}

package enum CommandResponse: Codable, Sendable {
    case welcome(CommandSeat)
    case admitted(UInt64)
    case refused(UInt64)
}

package struct CommandFence: Sendable {
    package let seat: CommandSeat
    package private(set) var last: UInt64 = 0

    package init(_ seat: CommandSeat) { self.seat = seat }

    package enum Decision { case accept, refuse, close }

    /// Even a refused sequence has been consumed. No receipt ever means
    /// that a layout was verified, only that the request reached admission.
    package mutating func check(_ request: OwnerCommand, allowed: Set<String>, now: UInt64,
                                foreground: pid_t?) -> Decision {
        guard seat == request.seat, last < UInt64.max, request.sequence == last + 1 else { return .close }
        last = request.sequence
        guard allowed.contains(request.route), request.sent <= now, now - request.sent < 150_000_000,
              request.foreground > 1, request.route.hasPrefix("workspace.") || request.foreground == foreground
        else { return .refuse }
        return .accept
    }
}

/// All trust checks run before the channel can be used. A path or matching
/// UID alone is insufficient. Only the signed WM can host the route receiver.
package enum KeyChannel {
    package static var now: UInt64 { clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) }

    private static func path() throws -> String { try RailEndpoint.directory() + "halcyon-keys-v1.sock" }

    package static func connect() throws -> Int32 {
        let name = try path()
        let fd = try RailEndpoint.openSocket()
        do {
            try RailEndpoint.address(name) { Darwin.connect(fd, $0, $1) }
            try RailEndpoint.authenticate(fd, expecting: .writer, sameSigner: true)
            return fd
        } catch { close(fd); throw error }
    }

    package static func listen() throws -> (Int32, String) {
        let name = try path()
        let fd = try RailEndpoint.openSocket()
        var bound = false
        do {
            var st = stat()
            if lstat(name, &st) == 0 {
                guard st.st_uid == getuid(), st.st_mode & S_IFMT == S_IFSOCK, unlink(name) == 0
                else { throw SessionError.storage }
            } else if errno != ENOENT { throw SessionError.storage }
            try RailEndpoint.address(name) { Darwin.bind(fd, $0, $1) }
            bound = true
            guard chmod(name, 0o600) == 0, Darwin.listen(fd, 2) == 0 else { throw SessionError.transport }
            return (fd, name)
        } catch {
            close(fd)
            if bound { unlink(name) }
            throw error
        }
    }

    package static func accept(_ fd: Int32) throws -> Int32 {
        let peer = Darwin.accept(fd, nil, nil)
        guard peer >= 0 else { throw SessionError.transport }
        do {
            try RailEndpoint.configure(peer)
            try RailEndpoint.authenticate(peer, expecting: .input, sameSigner: true)
            return peer
        } catch { close(peer); throw error }
    }
}
