import Darwin
import DesktopCore
import Foundation
import LocalSystem

// The existing rail publishes these files independently by rename. Neither contains
// a source epoch, a complete window list or the actual original observation time.
package struct Publication: Sendable {
    package struct File: Sendable {
        package let data: Data
        package let age: Tick
        package init(_ data: Data, age: Tick) {
            self.data = data
            self.age = age
        }
    }

    package let placements: File
    package let occupancy: File?
    package init(_ placements: File, counts: File?) {
        self.placements = placements
        occupancy = counts
    }

    static func read() throws -> Self {
        // Use the OS per-user location. Do not trust a caller-supplied TMPDIR or cache path.
        var path = [CChar](repeating: 0, count: Int(PATH_MAX))
        let size = confstr(_CS_DARWIN_USER_TEMP_DIR, &path, path.count)
        guard size > 1 && size <= path.count else { throw Reason.untrustedPublication }
        let base = Darwin.open(&path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_DIRECTORY)
        guard base >= 0 else { throw Reason.absent }
        defer { close(base) }
        return try read(beneath: base)
    }

    package static func read(beneath base: Int32) throws -> Self {
        let uid = getuid()
        let name = "sketchybar-workspaces-\(uid)"
        var meta = stat()
        func ownedDirectory(_ fd: Int32) -> Bool {
            fstat(fd, &meta) == 0 && meta.st_uid == uid && meta.st_mode & S_IFMT == S_IFDIR
                && meta.st_mode & 0o7777 == 0o700
        }
        guard ownedDirectory(base) else { throw Reason.untrustedPublication }
        let fd = openat(base, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw errno == ENOENT ? Reason.absent : Reason.untrustedPublication }
        defer { close(fd) }
        guard ownedDirectory(fd) else { throw Reason.untrustedPublication }

        func readFile(_ name: String, maxBytes: Int) throws -> File {
            var before = stat()
            var actual = stat()
            var end = stat()
            guard fstatat(fd, name, &before, AT_SYMLINK_NOFOLLOW) == 0 else { throw Reason.absent }
            guard before.st_mode & S_IFMT == S_IFREG, before.st_uid == uid,
                before.st_mode & 0o7777 == 0o600, before.st_nlink == 1
            else { throw Reason.untrustedPublication }
            guard before.st_size > 0, before.st_size <= maxBytes else { throw Reason.outputLimit }
            let input = openat(fd, name, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
            guard input >= 0 else { throw Reason.untrustedPublication }
            defer { close(input) }
            func unchanged(_ item: stat) -> Bool {
                before.st_ino == item.st_ino && before.st_dev == item.st_dev && before.st_size == item.st_size
                    && before.st_ctimespec.tv_sec == item.st_ctimespec.tv_sec
                    && before.st_ctimespec.tv_nsec == item.st_ctimespec.tv_nsec
            }
            guard fstat(input, &actual) == 0, unchanged(actual) else { throw Reason.identityChanged }
            var bytes = Data(count: Int(before.st_size))
            let n = bytes.withUnsafeMutableBytes { Darwin.read(input, $0.baseAddress, $0.count) }
            guard n == bytes.count, bytes.last == 10, fstatat(fd, name, &end, AT_SYMLINK_NOFOLLOW) == 0,
                unchanged(end)
            else { throw Reason.identityChanged }

            let time = before.st_mtimespec
            let now = clock_gettime_nsec_np(CLOCK_REALTIME)
            guard time.tv_sec > 0, Tick(time.tv_sec) <= now / sec, (0..<1_000_000_000).contains(time.tv_nsec)
            else { throw Reason.outOfOrder }
            let written = Tick(time.tv_sec) * sec + Tick(time.tv_nsec)
            guard written <= now else { throw Reason.outOfOrder }
            return File(bytes, age: now - written)
        }
        let placement = try readFile("snapshot.tsv", maxBytes: 1_048_576)
        let occupancy = try? readFile("occupied.txt", maxBytes: 131_072)
        return Self(placement, counts: occupancy)
    }
}
