import Darwin
import Foundation

extension Profile {
    package static func local() throws -> Profile {
        // The CLI and the bar can have different environment variables.
        // Use the kernel's per-user temporary directory in both processes.
        var bytes = [CChar](repeating: 0, count: 1024)
        let size = confstr(_CS_DARWIN_USER_TEMP_DIR, &bytes, bytes.count)
        guard size > 1, size <= bytes.count else { throw BarError.storage }
        let root = String(decoding: bytes.prefix(size - 1).map { UInt8(bitPattern: $0) }, as: UTF8.self)
        var st = stat()
        guard root.hasSuffix("/"), lstat(root, &st) == 0, st.st_uid == getuid(),
              st.st_mode & S_IFMT == S_IFDIR, st.st_mode & 0o077 == 0 else { throw BarError.storage }
        return try Profile(home: NSHomeDirectory(), directory: root + "halcyon-meters-v1")
    }
}

// A named temporary copy survives rebuilding the checkout and disappears
// after rollback. Only a short-lived bar callback runs between owner commands.
// A stable, locked inode serializes callbacks with takeover and restoration.
package final class TrialStorage {
    private let profile: Profile
    private let fd: Int32
    private static let capacity = 1024

    package init(_ profile: Profile, waiting: Bool) throws {
        var st = stat()
        let path = profile.directory
        guard mkdir(path, 0o700) == 0 || errno == EEXIST,
              lstat(path, &st) == 0, st.st_uid == getuid(),
              st.st_mode & S_IFMT == S_IFDIR, st.st_mode & 0o077 == 0 else { throw BarError.storage }
        let fd = open(path + "/pulse", O_CLOEXEC | O_CREAT | O_NOFOLLOW | O_RDWR | O_NONBLOCK, 0o600)
        guard fd >= 0 else { throw BarError.storage }
        guard fstat(fd, &st) == 0, st.st_uid == getuid(), st.st_nlink == 1,
              st.st_mode & S_IFMT == S_IFREG, st.st_mode & 0o077 == 0 else {
            close(fd)
            throw BarError.storage
        }
        let deadline = SketchyBar.now + (waiting ? 2_000_000_000 : 0)
        while flock(fd, LOCK_EX | LOCK_NB) != 0 {
            guard (errno == EWOULDBLOCK || errno == EINTR), SketchyBar.now < deadline else {
                close(fd)
                throw BarError.busy
            }
            usleep(5_000)
        }
        self.profile = profile
        self.fd = fd
    }

    deinit { close(fd) }

    package func read() -> Pulse? {
        var bytes = [UInt8](repeating: 0, count: Self.capacity + 1)
        let count = pread(fd, &bytes, bytes.count, 0)
        guard count > 0, count <= Self.capacity else { return nil }
        return try? JSONDecoder().decode(Pulse.self, from: Data(bytes.prefix(count)))
    }

    package func write(_ pulse: Pulse) throws {
        let data = try JSONEncoder().encode(pulse)
        guard data.count <= Self.capacity,
              data.withUnsafeBytes({ pwrite(fd, $0.baseAddress!, data.count, 0) }) == data.count,
              ftruncate(fd, off_t(data.count)) == 0 else { throw BarError.storage }
    }

    // Only stage the running executable, under a fresh UUID. Never evaluate
    // a path supplied by another process as a command or a cleanup target.
    package func stage(_ trial: Trial) throws {
        guard let source = Bundle.main.executableURL else { throw BarError.storage }
        let target = profile.helper(trial)
        try FileManager.default.copyItem(atPath: source.resolvingSymlinksInPath().path, toPath: target)
        var info = stat()
        guard lstat(target, &info) == 0, info.st_uid == getuid(), info.st_nlink == 1,
              info.st_mode & S_IFMT == S_IFREG, chmod(target, 0o700) == 0, access(target, X_OK) == 0 else {
            unlink(target)
            throw BarError.storage
        }
    }

    // Once stopping, even an unconfirmed restore may only be retried in the
    // rollback direction. A later callback must never resume publication.
    package func disarm(_ trial: Trial) {
        guard var pulse = read(), pulse.trial == trial, pulse.armed else { return }
        pulse.armed = false
        do { try write(pulse) } catch { ftruncate(fd, 0) }
    }

    package func forget(_ trial: Trial) {
        unlink(profile.helper(trial))
        if read()?.trial == trial { ftruncate(fd, 0) }
    }
}
