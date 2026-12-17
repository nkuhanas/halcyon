import Darwin
import DesktopProfile
import Foundation
import KeyboardPolicy
import PointerPolicy
import Synchronization

package protocol KeyMappingPort {
    var list: [KeyService] { get }
    func mapping(_ info: KeyService) throws -> [[String: UInt64]]
    func change(_ info: KeyService, from previous: [[String: UInt64]], to next: [[String: UInt64]]) throws
}

extension HIDKeyboards: KeyMappingPort {}

/// The only reversible state is an exact pair of volatile modifier mappings
/// installed on one known service. Never replace or clear someone else's map.
package struct KeyLease {
    package private(set) var owned: [KeyService] = []

    package init() {}

    /// A signed child confirmed these exact service lifetimes over its
    /// anonymous reply pipe. This evidence never survives the owning process.
    package init(acknowledged: [KeyService]) { owned = acknowledged }

    package mutating func reconcile(_ port: some KeyMappingPort) throws {
        owned.removeAll { !port.list.contains($0) }
        for item in port.list {
            let current = try port.mapping(item)
            if current == item.mapping && owned.contains(item) { continue }
            guard current.isEmpty else { throw KeyIssue.collision }
            // A write can take effect even when readback fails. Remember
            // every attempted install before making the call.
            if !owned.contains(item) { owned.append(item) }
            try port.change(item, from: [], to: item.mapping)
        }
    }

    package mutating func release(_ port: some KeyMappingPort) -> Bool {
        owned.removeAll { service in
            guard port.list.contains(service) else { return true }
            do {
                let value = try port.mapping(service)
                guard value == service.mapping else { return true }
                try port.change(service, from: value, to: [])
                return true
            } catch { return false }
        }
        return owned.isEmpty
    }
}

struct KeyReply: Codable, Sendable {
    let state: KeyboardReport.Mode
    let services: [KeyService]
}

/// One synchronous helper per armed login, protected by the existing input
/// job and a second exclusive lease. No event tap, key events or independent
/// startup. EOF on the anonymous pipe also runs cleanup after an app crash.
enum Guardian {
    static func run() throws {
        var bytes = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let parent = getppid()
        var input = stat()
        guard parent > 1, proc_pidpath(parent, &bytes, UInt32(bytes.count)) > 0,
              String(decoding: bytes.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
                == Bundle.main.executablePath, fstat(STDIN_FILENO, &input) == 0,
              input.st_mode & S_IFMT == S_IFIFO else { throw KeyIssue.device }
        signal(SIGPIPE, SIG_IGN)
        signal(SIGTERM, SIG_IGN)
        let store = PointerStore.installed
        let claim = try store.guardKeys()
        defer { close(claim) }
        var lease = KeyLease()
        var devices = Set<KeyDevice>()
        func release() -> Bool {
            for _ in 0..<3 {
                if lease.owned.isEmpty { return true }
                if let hardware = try? HIDKeyboards(allowed: devices), lease.release(hardware) { return true }
                usleep(25_000)
            }
            return false
        }
        defer { _ = release() }
        while true {
            var byte: UInt8 = 0
            let count = read(STDIN_FILENO, &byte, 1)
            if count < 0 && errno == EINTR { continue }
            guard count == 1, byte == 1, parent == getppid() else { break }
            var reply = KeyReply(state: .mapping, services: [])
            do {
                let snapshot = try ProfileSnapshot.current()
                let p = snapshot.profile
                guard snapshot.keyboardEnrolled,
                      let prefs = try store.keyboard(p.id, routes: Set(p.bindings.values)) else { return }
                let allowed = Set(prefs.defaults.devices.map(\.id))
                if allowed != devices {
                    guard release() else { return }
                    devices = allowed
                }
                if Incumbent.active() {
                    reply = KeyReply(state: .incumbent, services: [])
                } else {
                    let hardware = try HIDKeyboards(allowed: devices)
                    try lease.reconcile(hardware)
                    reply = KeyReply(state: hardware.list.isEmpty ? .waiting : .ready, services: hardware.list)
                }
            } catch KeyIssue.collision {
                reply = KeyReply(state: .unrecognized, services: [])
            } catch {}
            if reply.state != .ready && !release() { return }
            let response = try JSONEncoder().encode(reply) + Data([10])
            guard response.count < 4096 else { return }
            try FileHandle.standardOutput.write(contentsOf: response)
            if reply.state != .ready && reply.state != .waiting { return }
        }
    }
}

/// On the parent side there is at most one reconciliation in flight plus
/// one invalidation. Never read a pipe synchronously from a tap callback.
@MainActor final class KeyGuardian {
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private var source: DispatchSourceRead?
    private var timeout: DispatchWorkItem?
    private var pending = Data()
    private var dirty = false
    private var stopped = false
    private final class Receipt: Sendable {
        let services = Mutex<[KeyService]>([])
    }
    private let acknowledged = Receipt()
    var reply: ((KeyReply) -> Void)?

    func start() throws {
        guard let url = Bundle.main.executableURL else { throw KeyIssue.device }
        process.executableURL = url
        process.arguments = ["--key-guardian"]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        // EOF covers parent death. If the helper itself is killed, its
        // defers cannot run. Take over *cleanup only*, after it has exited,
        // under the same exclusive lease. Never adopt a table on startup.
        process.terminationHandler = { [acknowledged] child in
            guard child.terminationReason == .uncaughtSignal || child.terminationStatus != 0 else { return }
            let last = acknowledged.services.withLock { $0 }
            guard !last.isEmpty, let claim = try? PointerStore.installed.guardKeys() else { return }
            defer { close(claim) }
            var recovery = KeyLease(acknowledged: last)
            let allowed = Set(last.map(\.device))
            for _ in 0..<3 {
                if let port = try? HIDKeyboards(allowed: allowed), recovery.release(port) { return }
                usleep(25_000)
            }
        }
        try process.run()
        let readHandle = output.fileHandleForReading
        let fd = readHandle.fileDescriptor
        let listener = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        source = listener
        listener.setCancelHandler { try? readHandle.close() }
        listener.setEventHandler { [weak self] in self?.readReply(fd) }
        listener.resume()
        refresh()
    }

    func refresh() {
        guard !stopped else { return }
        guard timeout == nil else { dirty = true; return }
        let wait = DispatchWorkItem { [weak self] in self?.failed() }
        timeout = wait
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: wait)
        do { try input.fileHandleForWriting.write(contentsOf: Data([1])) }
        catch { failed() }
    }

    private func readReply(_ fd: Int32) {
        guard !stopped else { return }
        var bytes = [UInt8](repeating: 0, count: 4096)
        let count = Darwin.read(fd, &bytes, bytes.count)
        if count < 0 && errno == EINTR { return }
        guard count > 0, timeout != nil, pending.count + count <= 4096 else { failed(); return }
        pending.append(contentsOf: bytes.prefix(count))
        guard pending.last == 10 else { return }
        guard let value = try? JSONDecoder().decode(KeyReply.self, from: pending), value.services.count <= 16,
              Set(value.services.map(\.sender)).count == value.services.count else { failed(); return }
        acknowledged.services.withLock { $0 = value.services }
        timeout?.cancel()
        timeout = nil
        pending.removeAll(keepingCapacity: true)
        if dirty { dirty = false; refresh() } else { reply?(value) }
    }

    private func failed() {
        guard !stopped else { return }
        reply?(KeyReply(state: .interrupted, services: []))
        stop()
    }

    func stop() {
        guard !stopped else { return }
        stopped = true
        reply = nil
        timeout?.cancel()
        timeout = nil
        source?.cancel()
        source = nil
        try? input.fileHandleForWriting.close()
    }
}
