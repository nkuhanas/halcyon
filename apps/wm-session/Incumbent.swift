import AppKit
import BarChild
import CryptoKit
import Darwin
import Foundation
import OwnerDesktop

package enum TrialError: String, Error, Sendable, Codable {
    case process, channel, timeout, incompatible, busy, unrecovered, lease, cancelled, disabled, pauseFailed
    case unsafeSession, remoteInput, sharedStream, lost, restoreFailed, inventory, access, shortcut, topology, fixture
    case unverified, interruptedLayout, incompleteReturn, missingVisibility, controller, unsupported
    case writeTimeout, writeRefused, frameMismatch, streamMismatch, sizeMismatch, originMismatch, parkMismatch
    case reusedWindow, unsettledWindow, unconfirmedClose
    case landingLost, landingLaunchExpired, readback, changedFrame, focusChanged, noTarget, capacity, parking, refused

    package static func failure(_ reason: WMFailure) -> TrialError {
        switch reason {
        case .identityChanged, .ambiguous, .stale, .incomplete, .missingWindow: .inventory
        case .display: .topology
        case .noCorner: .parking
        case .noReadback: .readback
        case .drift: .changedFrame
        case .focusChanged: .focusChanged
        case .noTarget: .noTarget
        case .unsupported: .unsupported
        case .capacity: .capacity
        case .revoked, .leaseLost: .lost
        case .refused: .refused
        }
    }
}

// The incumbent retains its in-memory workspace trees. The only commands
// that can change it are explicit off and idempotent on. Never toggle.
package enum Mode: Equatable, Sendable {
    case enabled, disabled

    package static func read(_ data: Data) throws -> Self {
        // Pinned event schema. The disabled event omits the optional mode.
        // Refuse ambiguous input, including duplicate JSON keys.
        switch String(decoding: data, as: UTF8.self) {
        case #"{"_event":"mode-changed","mode":"main"}"#: return .enabled
        case #"{"_event":"mode-changed"}"#: return .disabled
        default: throw TrialError.incompatible
        }
    }
}

struct PinnedFile {
    let path: String
    private let record: stat

    init(_ path: String, sha: String) throws {
        self.path = path
        let url = URL(fileURLWithPath: path)
        var info = stat()
        guard url.resolvingSymlinksInPath().path == path, lstat(path, &info) == 0,
              info.st_mode & S_IFMT == S_IFREG, info.st_mode & 0o022 == 0,
              info.st_uid == 0 || info.st_uid == getuid(), info.st_size > 0, info.st_size <= 32 * 1024 * 1024,
              access(path, X_OK) == 0, let data = try? Data(contentsOf: url),
              SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == sha else {
            throw TrialError.incompatible
        }
        record = info
        try check()
    }

    func check() throws {
        var s = stat()
        guard lstat(path, &s) == 0, s.st_dev == record.st_dev, s.st_ino == record.st_ino,
              s.st_ctimespec.tv_sec == record.st_ctimespec.tv_sec,
              s.st_ctimespec.tv_nsec == record.st_ctimespec.tv_nsec,
              s.st_size == record.st_size else { throw TrialError.incompatible }
    }
}

struct Incumbent {
    private let client: PinnedFile
    private let server: PinnedFile
    let lifetime: Lifetime

    private static func serverFile() throws -> PinnedFile {
        try PinnedFile("/Applications/AeroSpace.app/Contents/MacOS/AeroSpace",
                       sha: "79bc3a90b71fd0a32d05e7a142fc3b905175980617a20f3aad8d56acfc9c5088")
    }

    static func openBackup() throws {
        try serverFile().check()
        _ = try BarChild.capture("/usr/bin/open", ["-gj", "/Applications/AeroSpace.app"],
                                 timeout: 3 * Clock.second, limit: 1024)
    }

    init() throws {
        client = try PinnedFile("/opt/homebrew/Caskroom/aerospace/0.22.1-Beta/AeroSpace-v0.22.1-Beta/bin/aerospace",
                               sha: "6e3ca3e32f42156e5a47aa18356e77f4023075fa69fe5cc51e6e4b68f2853406")
        server = try Self.serverFile()
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: "bobko.aerospace")
        guard apps.count == 1 else { throw TrialError.incompatible }
        lifetime = try Lifetime(apps[0].processIdentifier)
        guard try lifetime.executable() == server.path else { throw TrialError.incompatible }
    }

    func validate() throws {
        try client.check()
        try server.check()
        guard lifetime.current else { throw TrialError.lost }
    }

    func monitor(_ expected: Mode) throws -> TrialChild {
        try validate()
        let child = try TrialChild(client.path, ["subscribe", "mode-changed"], subscription: true)
        guard try Mode.read(child.line(until: Clock.now + 1_200 * Clock.ms)) == expected, child.quiet else {
            throw expected == .enabled ? TrialError.disabled : TrialError.pauseFailed
        }
        return child
    }

    func mode() throws -> Mode {
        try validate()
        let child = try TrialChild(client.path, ["subscribe", "mode-changed"], subscription: true)
        let current = try Mode.read(child.line(until: Clock.now + 1_200 * Clock.ms))
        guard child.quiet else { throw TrialError.lost }
        return current
    }

    func pause() throws {
        try validate()
        _ = try BarChild.capture(client.path, ["enable", "--fail-if-noop", "off"],
                                 timeout: 2 * Clock.second, limit: 1024)
    }

    func resume() throws {
        // If the pause timed out it may still have taken effect. Queue
        // an explicit on even if the first read would still show main.
        for attempt in 0..<3 {
            if attempt != 0 { usleep(120_000) }
            try validate()
            if let _ = try? BarChild.capture(client.path, ["enable", "on"],
                                             timeout: 2 * Clock.second, limit: 1024),
               (try? mode()) == .enabled {
                return
            }
        }
        throw TrialError.restoreFailed
    }
}
