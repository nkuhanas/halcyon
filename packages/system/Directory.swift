import Darwin
import DesktopCore
import Foundation

// All participants open the same inode. Never unlink a lock or infer liveness from a PID.
package final class Directory {
    package let identity: PeerIdentity
    private let fd: Int32
    private let path: String
    private var held = false
    private var boundEndpoint: (dev_t, ino_t)?
    // Only qualification hosts supply an isolated namespace. The CLI always selects the login.
    package init(isolated: UUID? = nil) throws {
        let id = try PeerIdentity()
        identity = id
        let suffix = isolated.map { "." + $0.uuidString.lowercased() } ?? ""
        let directory = "/private/tmp/halcyon.\(id.login.user).\(id.login.audit)" + suffix
        path = directory + "/observer"
        guard mkdir(directory, 0o700) == 0 || errno == EEXIST else { throw Reason.unauthorized }
        let opened = Darwin.open(directory, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        var details = stat()
        guard opened >= 0, fstat(opened, &details) == 0,
            details.st_uid == id.login.user, details.st_mode & 0o7777 == 0o700
        else {
            if opened >= 0 { close(opened) }
            throw Reason.unauthorized
        }
        fd = opened
    }
    deinit { Darwin.close(fd) }
    package func claim() throws -> Bool {
        guard !held else { throw Reason.alreadyRunning }
        if flock(fd, LOCK_EX | LOCK_NB) == 0 {
            held = true
            return true
        }
        guard errno == EWOULDBLOCK else { throw Reason.unauthorized }
        return false
    }

    private func address<T>(_ block: (UnsafePointer<sockaddr>, socklen_t) throws -> T) throws -> T {
        var address = sockaddr_un()
        let bytes = path.utf8CString
        guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { throw Reason.resourceLimit }
        address.sun_family = sa_family_t(AF_UNIX)
        let len = socklen_t(MemoryLayout<sockaddr_un>.size)
        address.sun_len = UInt8(len)
        withUnsafeMutableBytes(of: &address.sun_path) { dest in
            bytes.withUnsafeBytes { src in dest.copyBytes(from: src) }
        }
        return try withUnsafePointer(to: &address) { ptr in
            try ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { try block($0, len) }
        }
    }

    private func checkedEndpoint() throws -> Bool {
        var details = stat()
        guard fstatat(fd, "observer", &details, AT_SYMLINK_NOFOLLOW) == 0 else {
            if errno == ENOENT { return false }
            throw Reason.unauthorized
        }
        guard details.st_mode & S_IFMT == S_IFSOCK, details.st_uid == identity.login.user else {
            throw Reason.unauthorized
        }
        return true
    }
    // Even the exclusive lock holder must refuse an unexpected live endpoint.
    package func clearStale() throws {
        guard held else { throw Reason.unauthorized }
        guard try checkedEndpoint() else { return }
        let probe = try Socket(socket(AF_UNIX, SOCK_STREAM, 0))
        let absent = try address { addr, size in
            Darwin.connect(probe.fd, addr, size) != 0 && errno == ECONNREFUSED
        }
        guard absent, try checkedEndpoint(), unlinkat(fd, "observer", 0) == 0 else {
            throw Reason.alreadyRunning
        }
    }
    package func listen() throws -> Socket {
        try clearStale()
        let server = try Socket(socket(AF_UNIX, SOCK_STREAM, 0))
        let bound = try address { addr, size in Darwin.bind(server.fd, addr, size) == 0 }
        guard bound else { throw Reason.unavailable }
        var details = stat()
        guard fstatat(fd, "observer", &details, AT_SYMLINK_NOFOLLOW) == 0, try checkedEndpoint() else {
            throw Reason.unauthorized
        }
        boundEndpoint = (details.st_dev, details.st_ino)
        guard Darwin.listen(server.fd, 128) == 0 else {
            removeEndpoint()
            throw Reason.unavailable
        }
        return server
    }
    package func removeEndpoint() {
        var details = stat()
        if held, let expected = boundEndpoint, (try? checkedEndpoint()) == true,
            fstatat(fd, "observer", &details, AT_SYMLINK_NOFOLLOW) == 0,
            details.st_dev == expected.0, details.st_ino == expected.1
        {
            _ = unlinkat(fd, "observer", 0)
        }
        boundEndpoint = nil
    }
    package func connect(until deadline: Tick) throws -> Socket {
        guard !held, try checkedEndpoint() else { throw Reason.busy }
        let client = try Socket(socket(AF_UNIX, SOCK_STREAM, 0))
        let rc = try address { addr, size in Darwin.connect(client.fd, addr, size) }
        if rc != 0 {
            guard errno == EINPROGRESS else { throw Reason.noSession }
            var pollers = [watches(client.fd, writable)]
            guard try waitFor(&pollers, until: deadline) > 0, pollers[0].revents & ended == 0 else {
                throw Reason.noSession
            }
        }
        try identity.check(client.fd)
        return client
    }
}
