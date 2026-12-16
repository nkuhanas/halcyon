import BarChild
import CryptoKit
import Darwin
import Foundation

// The live boundary is an argument vector to one qualified SketchyBar client.
// Its child has no inherited shell command, working input, or writable files.
package struct SketchyBar: BarExchange {
    private static let binary = "/opt/homebrew/Cellar/sketchybar/2.24.0/bin/sketchybar"
    private static let digest = "7491ef79de3e650a9037a69ed091b35689078c6e9ae661d770e1aa8f63d4c2b3"
    private let identity: stat

    package init() throws {
        var value = stat()
        let path = Self.binary
        guard lstat(path, &value) == 0, value.st_mode & S_IFMT == S_IFREG,
              value.st_mode & 0o022 == 0, value.st_uid == getuid() || value.st_uid == 0,
              (1...4_194_304).contains(value.st_size), access(path, X_OK) == 0,
              let bytes = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe),
              SHA256.hash(data: bytes).map({ String(format: "%02x", $0) }).joined() == Self.digest
        else { throw BarError.unsupported }
        identity = value
    }

    package func perform(_ request: BarRequest) throws -> Data {
        let path = Self.binary
        var value = stat()
        guard lstat(path, &value) == 0, value.st_dev == identity.st_dev, value.st_ino == identity.st_ino,
              value.st_size == identity.st_size, value.st_ctimespec.tv_sec == identity.st_ctimespec.tv_sec,
              value.st_ctimespec.tv_nsec == identity.st_ctimespec.tv_nsec else { throw BarError.unsupported }
        return try Self.translateFailure {
            try BarChild.capture(path, request.arguments, timeout: 800_000_000, limit: Replies.limit)
        }
    }

    private static func translateFailure(_ body: () throws -> Data) throws -> Data {
        do { return try body() }
        catch ChildError.timeout { throw BarError.timeout }
        catch ChildError.invalid { throw BarError.invalid }
        catch { throw BarError.failed }
    }

    package static var now: UInt64 { BarChild.now }

    package static func collect(pid: pid_t, source: Int32, deadline: UInt64) throws -> Data {
        try translateFailure { try BarChild.collect(pid: pid, source: source, deadline: deadline, limit: Replies.limit) }
    }
}
