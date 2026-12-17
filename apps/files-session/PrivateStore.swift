import Darwin
import Foundation
import Security

package enum FileIssue: String, Error, Sendable {
    case storage, busy, timeout, unsupported, permission, invalidTarget, changedTarget, offline
    case interrupted, terminal, wrongWorkspace, receiver, wrongTab, loading, selection, noEffect
    case ambiguous, capacity, unreadable, stale, issueUnknown

    package var message: String {
        switch self {
        case .storage: "Halcyon’s private Files folder is unavailable."
        case .busy: "Another folder request is still running."
        case .timeout: "The request timed out."
        case .unsupported: "The installed Yazi and ya versions need qualification."
        case .permission: "This folder is not accessible."
        case .invalidTarget: "Choose an existing local folder or file."
        case .changedTarget: "The item changed during the request."
        case .offline: "Yazi did not answer."
        case .interrupted: "Your active application changed."
        case .terminal: "The new Ghostty window could not be confirmed."
        case .wrongWorkspace: "The workspace changed."
        case .receiver: "The Yazi session changed."
        case .wrongTab: "The active tab changed."
        case .loading: "The folder has not finished loading."
        case .selection: "The selection changed."
        case .noEffect: "Yazi did not confirm the requested item."
        case .ambiguous: "More than one window could handle this request."
        case .capacity: "This session exceeds the safe inspection limit."
        case .unreadable: "The Yazi response was incomplete."
        case .stale: "The original window is no longer available."
        case .issueUnknown: "The outcome could not be verified."
        }
    }
}

package enum PrivateStore {
    static var now: UInt64 { clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) }

    // Foundation abbreviates /private/tmp to /tmp. DDS compares the actual
    // path bytes, so keep the canonical realpath spelling when matching.
    static func canonical(_ path: String) throws -> String {
        guard let full = realpath(path, nil) else { throw FileIssue.invalidTarget }
        defer { free(full) }
        guard let value = String(validatingCString: full) else { throw FileIssue.invalidTarget }
        return value
    }

    static func ensure(_ folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        var info = stat()
        guard lstat(folder.path, &info) == 0, info.st_uid == getuid(),
              info.st_mode & S_IFMT == S_IFDIR, info.st_mode & 0o7777 == 0o700
        else { throw FileIssue.storage }
    }

    static func lock(_ folder: URL, name: String, wait: UInt64) throws -> Int32 {
        let path = folder.appendingPathComponent(name + ".lock").path
        let fd = open(path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK, 0o600)
        guard fd >= 0 else { throw FileIssue.storage }
        guard regular(fd) != nil else { close(fd); throw FileIssue.storage }
        let deadline = now + wait
        repeat {
            if flock(fd, LOCK_EX | LOCK_NB) == 0 { return fd }
            if errno != EWOULDBLOCK || now >= deadline { break }
            usleep(8_000)
        } while now < deadline
        close(fd)
        throw FileIssue.busy
    }

    private static func regular(_ fd: Int32) -> Int? {
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == getuid(), info.st_nlink == 1,
              info.st_mode & S_IFMT == S_IFREG, info.st_mode & 0o7777 == 0o600 else { return nil }
        return Int(info.st_size)
    }

    static func read(_ url: URL, limit: Int) -> Data? {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        guard let count = regular(fd), (1...limit).contains(count) else { return nil }
        var data = Data(count: count)
        guard data.withUnsafeMutableBytes({ Darwin.read(fd, $0.baseAddress, count) }) == count else { return nil }
        return data
    }

    static func write(_ data: Data, to url: URL) throws {
        let path = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString).path
        let fd = open(path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw FileIssue.storage }
        defer { close(fd); unlink(path) }
        guard data.withUnsafeBytes({ Darwin.write(fd, $0.baseAddress, data.count) }) == data.count,
              rename(path, url.path) == 0 else { throw FileIssue.storage }
    }

    static func loginFolder() throws -> (UInt32, URL) {
        var login: SecuritySessionId = 0
        var flags = SessionAttributeBits()
        guard SessionGetInfo(callerSecuritySession, &login, &flags) == errSecSuccess,
              flags.contains(.sessionHasGraphicAccess), !flags.contains(.sessionIsRemote)
        else { throw FileIssue.permission }
        var path = [CChar](repeating: 0, count: Int(PATH_MAX))
        let size = confstr(_CS_DARWIN_USER_TEMP_DIR, &path, path.count)
        guard (2...path.count).contains(size) else { throw FileIssue.storage }
        let temp = String(decoding: path.prefix(size - 1).map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return (login, URL(fileURLWithPath: temp, isDirectory: true))
    }
}
