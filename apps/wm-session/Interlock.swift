import Darwin
import Foundation

// These lock files live in the system-selected private temp directory.
// Keep the inodes stable across launches. P allows passive preflight, p is
// native preparation, A fences a writer, N reserves the native desktop
// between sessions. Both file locks must be free to replace a dead writer.
package final class Interlock {
    package enum State: Equatable { case clean, preparing, armed, dormant }
    private let control: Int32
    private let writer: Int32
    private let cancel: Int32
    private var ownsControl = false
    private var ownsWriter = false
    private var token: String?

    package init(directory: Int32? = nil) throws {
        let base: Int32
        if let directory {
            base = dup(directory)
        } else {
            var path = [CChar](repeating: 0, count: Int(PATH_MAX))
            let n = confstr(_CS_DARWIN_USER_TEMP_DIR, &path, path.count)
            guard n > 1 && n <= path.count else { throw TrialError.lease }
            base = Darwin.open(&path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        }
        guard base >= 0 else { throw TrialError.lease }
        defer { close(base) }
        var s = stat()
        guard fstat(base, &s) == 0, s.st_uid == getuid(), s.st_mode & S_IFMT == S_IFDIR,
              s.st_mode & 0o7777 == 0o700 else { throw TrialError.lease }
        func file(_ part: String) throws -> Int32 {
            let fd = openat(base, "halcyon-wm-v1." + part, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK, 0o600)
            guard fd >= 0 else { throw TrialError.lease }
            guard fstat(fd, &s) == 0, s.st_uid == getuid(), s.st_mode & S_IFMT == S_IFREG,
                  s.st_nlink == 1, s.st_mode & 0o7777 == 0o600 else {
                close(fd)
                throw TrialError.lease
            }
            return fd
        }
        let first = try file("guard")
        do { writer = try file("writer") }
        catch { close(first); throw error }
        do { cancel = try file("cancel") }
        catch { close(first); close(writer); throw error }
        control = first
    }

    deinit { close(cancel); close(writer); close(control) }

    private func record() throws -> (State, String?, Bool) {
        var bytes = [UInt8](repeating: 0, count: 128)
        let n = pread(control, &bytes, bytes.count, 0)
        if n == 0 { return (.clean, nil, false) }
        if n > 0, bytes[0] == 78 { return (.dormant, nil, false) }
        guard n > 2, n < bytes.count, [80, 112, 65].contains(bytes[0]), bytes[1] == 46 || bytes[1] == 81,
              let id = String(bytes: bytes[2..<n], encoding: .ascii) else { throw TrialError.lease }
        var request = [UInt8](repeating: 0, count: 128)
        let length = pread(cancel, &request, request.count, 0)
        guard length >= 0 else { throw TrialError.lease }
        return (bytes[0] == 65 ? .armed : .preparing, id, length >= id.utf8.count
            && request.prefix(id.utf8.count).elementsEqual(id.utf8))
    }

    package func state() throws -> State { try record().0 }
    // A journal can outlive either process. Never infer liveness from it.
    package func held() throws -> Bool {
        guard !ownsControl, !ownsWriter else { return true }
        for fd in [control, writer] {
            if flock(fd, LOCK_SH | LOCK_NB) != 0 {
                guard errno == EWOULDBLOCK else { throw TrialError.lease }
                return true
            }
            guard flock(fd, LOCK_UN) == 0 else { throw TrialError.lease }
        }
        return false
    }

    private func mark(_ value: UInt8, _ offset: off_t) throws {
        var byte = value
        guard pwrite(control, &byte, 1, offset) == 1 else { throw TrialError.lease }
    }
    package func requestStop() throws {
        // A late cancellation names its own session. It cannot recreate a
        // cleared journal or revoke the subsequent holder of the same path.
        guard let id = try record().1 else { return }
        let bytes = Data(id.utf8)
        guard bytes.withUnsafeBytes({ pwrite(cancel, $0.baseAddress!, bytes.count, 0) }) == bytes.count
        else { throw TrialError.lease }
    }

    private func lockControl() throws {
        if ownsControl { return }
        guard flock(control, LOCK_EX | LOCK_NB) == 0 else { throw TrialError.busy }
        ownsControl = true
    }

    private func lockWriter() throws {
        if ownsWriter { return }
        guard flock(writer, LOCK_EX | LOCK_NB) == 0 else { throw TrialError.busy }
        ownsWriter = true
    }

    package func prepare(pid: pid_t, birth: UInt64) throws -> String {
        try lockControl()
        try lockWriter()
        let previous = try state()
        guard pid == 0 ? birth == 0 : (previous == .clean || previous == .preparing)
        else { throw TrialError.busy }
        guard flock(writer, LOCK_UN) == 0 else { throw TrialError.lease }
        ownsWriter = false
        guard ftruncate(cancel, 0) == 0 else { throw TrialError.lease }
        let id = "\(UUID().uuidString)/\(pid)/\(birth)"
        let data = Data(((pid == 0 ? "p." : "P.") + id).utf8)
        guard data.withUnsafeBytes({ pwrite(control, $0.baseAddress!, data.count, 0) }) == data.count,
              ftruncate(control, off_t(data.count)) == 0
        else { throw TrialError.lease }
        token = id
        return id
    }

    package func enter(_ session: String) throws {
        try lockWriter()
        let (state, id, stop) = try record()
        guard !ownsControl, state == .preparing, id == session, !stop else { throw TrialError.lease }
        token = session
    }

    package func arm() throws {
        let (state, id, stop) = try record()
        guard ownsControl, state == .preparing, id == token, !stop else { throw TrialError.cancelled }
        try mark(65, 0)
    }

    package func ensure(_ required: State, cleaning: Bool = false) throws {
        let (state, id, stop) = try record()
        guard (ownsControl || ownsWriter), id == token, state == required else { throw TrialError.lease }
        if stop && !cleaning { throw TrialError.cancelled }
    }

    // No window writes or vendor commands during shutdown. Only the current
    // guardian can retire this token, and only after the writer has gone.
    package func release() throws {
        guard ownsControl, let token else { throw TrialError.lease }
        try lockWriter()
        let (state, id, _) = try record()
        guard id == token else { throw TrialError.lease }
        if state == .armed || token.hasSuffix("/0/0") {
            try mark(78, 0)
            guard ftruncate(control, 1) == 0 else { throw TrialError.lease }
        } else {
            guard ftruncate(control, 0) == 0 else { throw TrialError.lease }
        }
        _ = ftruncate(cancel, 0)
        self.token = nil
    }
}
