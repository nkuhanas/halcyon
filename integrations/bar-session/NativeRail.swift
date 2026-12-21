import BarChild
import Darwin
import Foundation
import Security

/// A presentation revision is local to the connection. It changes on selection,
/// visibility or occupancy, even if no layout tree was edited.
package struct NativeRail: Codable, Sendable, Equatable {
    package struct Page: Codable, Sendable, Equatable {
        package let displays: [UInt32]
        // One workspace per display, in display order.
        package let visible: [Int]
        package let selected: Int
        package let occupied: [Int]
        // The wire name predates three banks. A bar reads pages from either side of an update.
        private let bankSlots: [[Int]]
        var banks: [[Int]] { bankSlots }

        package init(displays: [UInt32], visible: [Int], selected: Int, occupied: Set<Int>, banks: [[Int]]) {
            self.displays = displays
            self.visible = visible
            self.selected = selected
            self.occupied = occupied.sorted()
            bankSlots = banks
        }

        // Each display draws the bank of the workspace it shows. The display with
        // the last of those banks also draws the banks folded onto it.
        package func slots(_ display: UInt32) -> [Int] {
            let drawn = visible.map { n in banks.firstIndex { $0.contains(n) } }
            guard let i = displays.firstIndex(of: display), i < drawn.count, let own = drawn[i] else { return [] }
            let last = drawn.allSatisfy { ($0 ?? 0) <= own }
            return banks.indices.filter { $0 == own || last && !drawn.contains($0) }.flatMap { banks[$0] }
        }

        package var valid: Bool {
            let slotsInUse = Set(banks.joined())
            let drawn = visible.compactMap { n in banks.firstIndex { $0.contains(n) } }
            return (2...3).contains(banks.count) && banks.allSatisfy { (1...10).contains($0.count) }
                && slotsInUse.count == banks.joined().count && slotsInUse.isSubset(of: 1...20)
                && (1...banks.count).contains(displays.count) && Set(displays).count == displays.count
                && !displays.contains(0) && visible.count == displays.count
                && drawn.count == visible.count && Set(drawn).count == drawn.count
                && visible.contains(selected) && occupied.count <= 20 && Set(occupied).count == occupied.count
                && occupied.allSatisfy(slotsInUse.contains)
        }
    }

    package let session: UUID
    package let revision: UInt64
    package let sent: UInt64
    package let page: Page
    package init(session: UUID, revision: UInt64, sent: UInt64, page: Page) {
        self.session = session
        self.revision = revision
        self.sent = sent
        self.page = page
    }

    package func fresh(_ now: UInt64) -> Bool { sent <= now && now - sent < 4_000_000_000 }

    package func accepts(after old: Self?, displays: [UInt32], now: UInt64) -> Bool {
        guard revision != 0, fresh(now), page.valid, page.displays == displays else { return false }
        guard let old else { return true }
        return session == old.session && sent >= old.sent && (revision > old.revision
            || (revision == old.revision && page == old.page))
    }

    package struct Selection: Codable, Sendable {
        let session: UUID
        let revision: UInt64
        let sent: UInt64
        package let slot: Int
        package let sequence: UInt64
        package init(_ rail: NativeRail, slot: Int, sequence: UInt64, now: UInt64) {
            session = rail.session
            revision = rail.revision
            sent = now
            self.slot = slot
            self.sequence = sequence
        }
        package func applies(to rail: NativeRail, after prior: UInt64, now: UInt64) -> Bool {
            session == rail.session && revision == rail.revision && sequence > prior
                && sent <= now && now - sent < 200_000_000 && rail.fresh(now)
                && rail.page.displays.contains { rail.page.slots($0).contains(slot) }
        }
    }
}

/// Only the WM binds. The bar authenticates the writer before accepting pages or sending clicks.
package enum RailEndpoint {
    package static func directory() throws -> String {
        var bytes = [CChar](repeating: 0, count: Int(PATH_MAX))
        let n = confstr(_CS_DARWIN_USER_TEMP_DIR, &bytes, bytes.count)
        var s = stat()
        guard (2...bytes.count).contains(n), lstat(&bytes, &s) == 0,
              s.st_uid == getuid(), s.st_mode & S_IFMT == S_IFDIR,
              s.st_mode & 0o7777 == 0o700 else { throw SessionError.storage }
        let path = String(decoding: bytes.prefix(n - 1).map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return path.hasSuffix("/") ? path : path + "/"
    }

    package static func path() throws -> String { try directory() + "halcyon-rail-v1.sock" }

    package static func address(_ path: String, _ operation: (UnsafePointer<sockaddr>, socklen_t) -> Int32) throws {
        var endpoint = sockaddr_un()
        let bytes = path.utf8CString
        let length = MemoryLayout<sockaddr_un>.size
        guard bytes.count <= MemoryLayout.size(ofValue: endpoint.sun_path) else { throw SessionError.storage }
        endpoint.sun_family = sa_family_t(AF_UNIX)
        endpoint.sun_len = UInt8(length)
        withUnsafeMutableBytes(of: &endpoint.sun_path) { $0.copyBytes(from: bytes.map { UInt8(bitPattern: $0) }) }
        let result = withUnsafePointer(to: &endpoint) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { operation($0, socklen_t(length)) }
        }
        guard result == 0 else { throw SessionError.transport }
    }

    package static func configure(_ fd: Int32) throws {
        var on: Int32 = 1
        guard fd > STDERR_FILENO, fcntl(fd, F_SETFD, FD_CLOEXEC) == 0,
              fcntl(fd, F_SETFL, O_NONBLOCK) == 0,
              setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout.size(ofValue: on))) == 0
        else { throw SessionError.transport }
    }

    package static func openSocket() throws -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        do { try configure(fd); return fd }
        catch { if fd >= 0 { close(fd) }; throw error }
    }

    package static func connectWriter() throws -> Int32 {
        let path = try path()
        let fd = try openSocket()
        do {
            try address(path) { Darwin.connect(fd, $0, $1) }
            try authenticate(fd, expecting: .writer)
            return fd
        } catch { close(fd); throw error }
    }

    package enum Peer: Sendable {
        case bar, writer, input, settings

        fileprivate var identifier: String {
            switch self {
            case .bar: "io.halcyon.bar"
            case .input: "io.halcyon.input"
            case .writer: "io.halcyon.wm"
            case .settings: "io.halcyon.settings"
            }
        }

        func accepts(_ executable: String) -> Bool {
            let home = FileManager.default.homeDirectoryForCurrentUser
            switch self {
            case .settings:
                return executable == home.appendingPathComponent("Applications/Halcyon Settings.app/Contents/MacOS/halcyon-settings").path
            case .input:
                return executable == home.appendingPathComponent("Applications/Halcyon Input.app/Contents/MacOS/halcyon-input").path
            case .writer:
                let bundle = home.appendingPathComponent("Applications/Halcyon WM.app/Contents/MacOS/halcyon-wm")
                return executable == bundle.path
            case .bar:
                let root = home.appendingPathComponent("Library/Application Support/Halcyon/Bar/releases")
                let file = URL(fileURLWithPath: executable), parent = file.deletingLastPathComponent()
                guard file.lastPathComponent == "halcyon-bar", parent.lastPathComponent.count == 64,
                      parent.lastPathComponent.allSatisfy(\.isHexDigit), parent.deletingLastPathComponent().path == root.path
                else { return false }
                let plist = home.appendingPathComponent("Library/LaunchAgents/io.halcyon.bar.plist")
                guard let data = try? Data(contentsOf: plist), data.count < 32_768,
                      let item = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
                else { return false }
                return item["ProgramArguments"] as? [String] == [executable, "login"]
            }
        }
    }

    /// Bind both directions to the connected task, not a client-provided PID.
    /// Ad-hoc validation plus local installation paths is not an OS sandbox
    /// against a user who can replace those installations.
    package static func authenticate(_ fd: Int32, expecting peer: Peer, sameSigner: Bool = false) throws {
        var token = audit_token_t()
        var size = socklen_t(MemoryLayout.size(ofValue: token))
        var session: SecuritySessionId = 0
        var flags = SessionAttributeBits()
        var console = stat()
        guard getuid() != 0, getuid() == geteuid(), stat("/dev/console", &console) == 0,
              console.st_uid == getuid(), SessionGetInfo(callerSecuritySession, &session, &flags) == errSecSuccess,
              flags.contains(.sessionHasGraphicAccess), !flags.contains(.sessionIsRemote),
              getsockopt(fd, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &size) == 0,
              size == MemoryLayout.size(ofValue: token), audit_token_to_euid(token) == getuid(),
              audit_token_to_asid(token) == session else { throw SessionError.transport }
        var code: SecCode?
        let attributes = [kSecGuestAttributeAudit as String: withUnsafeBytes(of: &token) { Data($0) }] as CFDictionary
        var path = [CChar](repeating: 0, count: Int(4 * MAXPATHLEN))
        guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess, let code,
              SecCodeCheckValidity(code, [], nil) == errSecSuccess,
              proc_pidpath_audittoken(&token, &path, UInt32(path.count)) > 0,
              peer.accepts(String(decoding: path.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self))
        else { throw SessionError.transport }
        if sameSigner {
            var current: SecCode?
            guard SecCodeCopySelf([], &current) == errSecSuccess, let current,
                  let ours = signer(current), let theirs = signer(code),
                  ours.certificate == theirs.certificate,
                  theirs.identifier == peer.identifier
            else { throw SessionError.transport }
        }
    }

    private static func signer(_ code: SecCode) -> (identifier: String, certificate: Data)? {
        var info: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
        var image: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &image) == errSecSuccess, let image,
              SecCodeCopySigningInformation(image, flags, &info) == errSecSuccess,
              let data = info as? [String: Any], let id = data[kSecCodeInfoIdentifier as String] as? String,
              let chain = data[kSecCodeInfoCertificates as String] as? [SecCertificate], let leaf = chain.first
        else { return nil }
        return (id, SecCertificateCopyData(leaf) as Data)
    }
}

/// A disconnected page can still label the banks, but never arm a key or
/// click. The first authenticated page on a new stream starts a fresh epoch.
/// Fast retries are finite. After that the existing meter pulse takes over.
package struct RailLink {
    package struct Attempt: Equatable, Sendable {
        fileprivate let epoch: UInt64
        package let milliseconds: Int
    }
    private static let backoff = [45, 95, 160, 210, 320, 520]
    private var epoch: UInt64 = 0
    private var index = 0
    private var pending: Attempt?
    package private(set) var last: NativeRail?
    private var bound = false

    package init() {}

    package func current(_ now: UInt64) -> NativeRail? {
        guard bound, let last, last.fresh(now) else { return nil }
        return last
    }

    package mutating func disconnect(reset: Bool = false) {
        bound = false
        pending = nil
        epoch &+= 1
        if reset { last = nil; index = 0 }
    }

    package mutating func next() -> Attempt? {
        guard !bound, pending == nil, index < Self.backoff.count else { return nil }
        pending = Attempt(epoch: epoch, milliseconds: Self.backoff[index])
        index += 1
        return pending
    }

    package mutating func consume(_ attempt: Attempt) -> Bool {
        guard pending == attempt else { return false }
        pending = nil
        return true
    }

    package mutating func receive(_ rail: NativeRail, displays: [UInt32], now: UInt64) -> Bool {
        guard rail.accepts(after: bound ? last : nil, displays: displays, now: now) else { return false }
        if !bound {
            epoch &+= 1
            pending = nil
            index = 0
        }
        last = rail
        bound = true
        return true
    }
}

/// One nonblocking, bounded stream on the main run loop. No requests are
/// replayed after a disconnect. A new connection receives a complete page.
@MainActor package final class RailStream<Incoming: Decodable> {
    private let fd: Int32
    private let input: DispatchSourceRead
    private var pending = Data()
    private let lost: () -> Void
    private let limit: Int
    private var open = true

    package init(_ fd: Int32, limit: Int = 4096, lost: @escaping () -> Void, handle: @escaping (Incoming) -> Bool) {
        self.fd = fd
        self.limit = limit
        self.lost = lost
        input = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        input.setCancelHandler { close(fd) }
        input.setEventHandler { [weak self] in self?.read(handle) }
        input.resume()
    }

    package func stop() {
        guard open else { return }
        open = false
        input.cancel()
    }

    package func send(_ item: some Encodable) {
        guard open else { return }
        do {
            var frame = try JSONEncoder().encode(item)
            frame.append(10)
            try Channel.send(frame, to: fd)
        } catch { stop(); lost() }
    }

    private func read(_ handle: (Incoming) -> Bool) {
        guard open else { return }
        var bytes = [UInt8](repeating: 0, count: 4096)
        let n = Darwin.recv(fd, &bytes, bytes.count, MSG_DONTWAIT)
        if n < 0 && (errno == EAGAIN || errno == EINTR) { return }
        if n > 0 {
            pending.append(contentsOf: bytes.prefix(n))
            var count = 0
            while let end = pending.firstIndex(of: 10) {
                let data = pending[..<end]
                guard count < 24, !data.isEmpty, data.count < limit,
                      let item = try? JSONDecoder().decode(Incoming.self, from: data), handle(item)
                else { stop(); lost(); return }
                pending.removeSubrange(...end)
                count += 1
            }
            if pending.count < limit { return }
        }
        stop()
        lost()
    }
}
