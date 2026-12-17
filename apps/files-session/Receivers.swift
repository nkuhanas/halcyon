import Darwin
import DesktopProfile
import Foundation

package struct ProcessLife: Codable, Equatable, Hashable, Sendable {
    package let pid: pid_t
    package let birth: UInt64

    package init(pid: pid_t, birth: UInt64) { self.pid = pid; self.birth = birth }

    static func details(_ pid: pid_t) -> proc_bsdinfo? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout.size(ofValue: info))
        guard pid > 1, proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
              info.pbi_pid == UInt32(pid), info.pbi_uid == getuid(), info.pbi_status != SZOMB,
              (1..<(UInt64.max / 1_000_000)).contains(info.pbi_start_tvsec),
              info.pbi_start_tvusec < 1_000_000 else { return nil }
        return info
    }

    package init?(_ pid: pid_t) {
        guard let info = Self.details(pid) else { return nil }
        self.init(pid: pid, birth: info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec)
    }

    private static func executable(_ pid: pid_t) -> String? {
        var bytes = [UInt8](repeating: 0, count: Int(PATH_MAX) * 4)
        guard proc_pidpath(pid, &bytes, UInt32(bytes.count)) > 0 else { return nil }
        return String(validating: bytes.prefix { $0 != 0 }, as: UTF8.self)
    }

    func running(_ path: String) -> Bool {
        ProcessLife(pid) == self && Self.executable(pid)?.utf8.elementsEqual(path.utf8) == true && ProcessLife(pid) == self
    }

    static let ghosttyPath = "/Applications/Ghostty.app/Contents/MacOS/ghostty"

    // On macOS Ghostty -e may go through Apple's root-owned login(1).
    // Full BSD info is intentionally unavailable across this UID boundary.
    // Read only the connecting edge. Neither endpoint gets this exception.
    package static func loginEdge(pid: pid_t, uid: uid_t, path: String, parent: pid_t) -> pid_t? {
        guard pid > 1, uid == 0, path == "/usr/bin/login", parent > 1, parent != pid else { return nil }
        return parent
    }

    private static func loginParent(_ pid: pid_t) -> pid_t? {
        var info = proc_bsdshortinfo()
        let size = Int32(MemoryLayout.size(ofValue: info))
        guard pid > 1, proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size,
              info.pbsi_pid == UInt32(pid), info.pbsi_status != SZOMB, info.pbsi_uid == 0,
              let parent = pid_t(exactly: info.pbsi_ppid), let path = executable(pid) else { return nil }
        return loginEdge(pid: pid, uid: info.pbsi_uid, path: path, parent: parent)
    }

    static func terminal(of pid: pid_t) -> Self? {
        guard let child = ProcessLife(pid), let info = details(pid),
              let parent = pid_t(exactly: info.pbi_ppid), parent != pid else { return nil }
        let login = loginParent(parent)
        guard let terminal = ProcessLife(login ?? parent), terminal.running(ghosttyPath),
              login == nil || loginParent(parent) == terminal.pid,
              details(pid)?.pbi_ppid == info.pbi_ppid, ProcessLife(pid) == child else { return nil }
        return terminal
    }
}

package struct Receiver: Codable, Hashable, Sendable {
    package let id: UInt64
    package let marker: UUID
    package let process: ProcessLife
    let terminal: ProcessLife?
    let profile: String
    // Ordinary shells can opt into a live palette without granting a
    // file-manager request permission to navigate their terminal.
    let paletteOnly: Bool

    init(id: UInt64, marker: UUID, process: ProcessLife, terminal: ProcessLife?, profile: String, paletteOnly: Bool = false) {
        self.id = id
        self.marker = marker
        self.process = process
        self.terminal = terminal
        self.paletteOnly = paletteOnly
        self.profile = profile
    }

    var alive: Bool {
        guard id > 0, id < (1 << 53),
              process.running(URL(fileURLWithPath: DesktopTerminal.yazi).resolvingSymlinksInPath().path)
        else { return false }
        if let terminal { return terminal == ProcessLife.terminal(of: process.pid) }
        return true
    }
}

/// A single, bounded registry per local graphical login. No filenames,
/// selections, window titles, cwd, clipboard data or history are kept here.
struct Receivers: Sendable {
    let login: UInt32
    let temp, directory: URL
    let profile: String
    private var index: URL { directory.appendingPathComponent("receivers.json") }

    init(profile: String) throws {
        (login, temp) = try PrivateStore.loginFolder()
        directory = temp.appendingPathComponent("halcyon-files-v1.\(login)", isDirectory: true)
        self.profile = profile
        try PrivateStore.ensure(directory)
    }

    private func load() throws -> [Receiver] {
        guard FileManager.default.fileExists(atPath: index.path) else { return [] }
        guard let data = PrivateStore.read(index, limit: 32_768),
              let values = try? JSONDecoder().decode([Receiver].self, from: data), values.count <= 64,
              Set(values.map(\.id)).count == values.count, Set(values.map(\.marker)).count == values.count,
              Set(values.map(\.process)).count == values.count, values.allSatisfy({ $0.paletteOnly || $0.terminal != nil })
        else { throw FileIssue.storage }
        return values
    }

    private func store(_ rows: [Receiver]) throws {
        let bytes = try JSONEncoder().encode(rows)
        guard rows.count <= 64, bytes.count <= 32_768 else { throw FileIssue.capacity }
        try PrivateStore.write(bytes, to: index)
    }

    /// A live host may still be between registration and exec. Prune dead
    /// processes here. Only accept an actual Yazi binary for dispatch.
    func current() throws -> [Receiver] {
        let lock = try PrivateStore.lock(directory, name: "index", wait: 100_000_000)
        defer { close(lock) }
        let all = try load()
        let valid = all.filter { ProcessLife($0.process.pid) == $0.process }
        if valid.count != all.count { try store(valid) }
        return valid.filter { $0.profile == profile && $0.alive }
    }

    func enroll(marker: UUID, paletteOnly: Bool = false) throws -> Receiver {
        let lock = try PrivateStore.lock(directory, name: "index", wait: 200_000_000)
        defer { close(lock) }
        var live = try load().filter { ProcessLife($0.process.pid) == $0.process }
        let parent = paletteOnly ? nil : ProcessLife.terminal(of: getpid())
        guard let process = ProcessLife(getpid()), paletteOnly || parent != nil,
              !live.contains(where: { $0.marker == marker || $0.process == process })
        else { throw FileIssue.terminal }
        // DDS passes integers through Lua. Use an exactly representable
        // random ID, never a PID, a workspace number or the last active ID.
        let id = UInt64.random(in: (1 << 48)..<(1 << 53))
        guard !live.contains(where: { $0.id == id }) else { throw FileIssue.ambiguous }
        let receiver = Receiver(id: id, marker: marker, process: process, terminal: parent, profile: profile,
                                paletteOnly: paletteOnly)
        live.append(receiver)
        try store(live)
        return receiver
    }
}
