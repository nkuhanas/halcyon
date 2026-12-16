import Darwin
import DesktopCore
import Foundation
private let sec: UInt64 = 1_000_000_000

// Projection for the R1 reader and the rail. Even a current projection is
// indirect evidence and never grants membership or mutation authority.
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
    package let configured: Bool
    package init(_ placements: File, counts: File?, configured: Bool = false) {
        self.configured = configured
        self.placements = placements
        occupancy = counts
    }

    package struct Inputs: Sendable {
        package let table: File
        package let focus: File?
        package init(table: File, focus: File?) {
            self.table = table
            self.focus = focus
        }
    }

    package static var directory: String { "aerospace-rail-\(getuid())" }

    // Creation belongs exclusively to the explicit bar session. The CLI
    // and its observer only open an existing, private directory.
    package static func openDirectory(create: Bool = false) throws -> Int32 {
        // Use the OS per-user location. Do not trust a caller-supplied TMPDIR or cache path.
        var path = [CChar](repeating: 0, count: Int(PATH_MAX))
        let size = confstr(_CS_DARWIN_USER_TEMP_DIR, &path, path.count)
        guard size > 1 && size <= path.count else { throw Reason.untrustedPublication }
        let base = Darwin.open(&path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_DIRECTORY)
        guard base >= 0 else { throw Reason.absent }
        defer { close(base) }
        return try openDirectory(beneath: base, create: create)
    }

    package static func openDirectory(beneath base: Int32, create: Bool) throws -> Int32 {
        let uid = getuid()
        let name = directory
        var meta = stat()
        func ownedDirectory(_ fd: Int32) -> Bool {
            fstat(fd, &meta) == 0 && meta.st_uid == uid && meta.st_mode & S_IFMT == S_IFDIR
                && meta.st_mode & 0o7777 == 0o700
        }
        guard ownedDirectory(base) else { throw Reason.untrustedPublication }
        if create, mkdirat(base, name, 0o700) != 0 && errno != EEXIST {
            throw Reason.untrustedPublication
        }
        let fd = openat(base, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw errno == ENOENT ? Reason.absent : Reason.untrustedPublication }
        guard ownedDirectory(fd) else { close(fd); throw Reason.untrustedPublication }
        return fd
    }

    package static func inputs(beneath base: Int32? = nil) throws -> Inputs {
        let uid = getuid()
        let fd = try base.map { try openDirectory(beneath: $0, create: false) } ?? openDirectory()
        defer { close(fd) }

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
        let table = try readFile("windows.tsv", maxBytes: 1_048_576)
        let focus: File?
        do { focus = try readFile("focus.tsv", maxBytes: 128) }
        catch Reason.absent { focus = nil }
        return Inputs(table: table, focus: focus)
    }
}
extension Publication {
    package struct Entry: Sendable {
        package let label: String
        package let ordinal: UInt32
        package let visible, focused: Bool
    }

    package func entries() throws -> [Entry] {
        guard let text = String(data: placements.data, encoding: .utf8), text.hasSuffix("\n")
        else { throw Reason.malformed }
        let lines = text.dropLast().split(separator: "\n", omittingEmptySubsequences: false)
        guard (1...4096).contains(lines.count) else { throw Reason.outputLimit }
        return try lines.map { line in
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard fields.count == 4, let ordinal = UInt32(fields[1]), ordinal != 0,
                  let visible = Bool(String(fields[2])), let focused = Bool(String(fields[3]))
            else { throw Reason.malformed }
            return Entry(label: String(fields[0]), ordinal: ordinal, visible: visible, focused: focused)
        }
    }

    package static func countTokens(_ value: Data) throws -> [Substring] {
        guard let text = String(data: value, encoding: .utf8), text.hasPrefix(" "), text.hasSuffix(" \n"),
              text.dropLast().allSatisfy({ $0 == " " || ($0.isASCII && $0.isNumber) })
        else { throw Reason.malformed }
        let tokens = text.dropLast().split(separator: " ")
        guard tokens.count <= 16_384 else { throw Reason.outputLimit }
        return tokens
    }
}
