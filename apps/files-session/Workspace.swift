import AppKit
import Foundation

/// Read the writer's existing, atomic checkpoint, never its command channel.
/// A home is only a hint. Require a fresh, active writer in this login AND
/// an independently visible, single, same-lifetime Ghostty window.
package struct WorkspaceCut: Decodable, Sendable, Equatable {
    package struct Home: Decodable, Sendable, Equatable {
        let pid: pid_t
        let birth: UInt64
        let alias: UInt32
        let slot: Int
        var life: ProcessLife { ProcessLife(pid: pid, birth: birth) }
    }
    private let version: Int
    private let login: UInt32
    private let visible: [Int]
    package let selected: Int
    private let homes: [Home]
    private let deferred: [Home]?

    package static func parse(_ bytes: Data, login: UInt32) throws -> Self {
        guard (1...262_144).contains(bytes.count), let value = try? JSONDecoder().decode(Self.self, from: bytes),
              value.version == 1, value.login == login, value.visible.contains(value.selected),
              value.selected > 0, Set(value.visible).count == value.visible.count,
              value.homes.count <= 1_024, value.homes.allSatisfy({ $0.pid > 1 && $0.birth > 0 && $0.alias > 0 }),
              Set(value.homes.map(\.alias)).count == value.homes.count else { throw FileIssue.wrongWorkspace }
        return value
    }

    package func match(_ life: ProcessLife, visibleAliases: [UInt32]) -> UInt32? {
        let matching = homes.filter { $0.life == life }
        guard matching.count == 1, matching[0].slot == selected, visibleAliases == [matching[0].alias],
              deferred?.contains(where: { $0.life == life }) != true else { return nil }
        return matching[0].alias
    }
}

struct OwnerScope: Sendable {
    private struct Health: Decodable {
        let phase: String
        let checked: UInt64
        let independent: Bool
    }
    let cut: WorkspaceCut
    let guardID: Data

    init(_ registry: Receivers) throws {
        func read(_ kind: String, _ limit: Int) throws -> Data {
            let file = registry.temp.appendingPathComponent("halcyon-wm-v1." + kind)
            guard let data = PrivateStore.read(file, limit: limit) else { throw FileIssue.wrongWorkspace }
            return data
        }
        guardID = try read("guard", 128)
        guard guardID.starts(with: "A.".utf8), guardID.count > 2,
              let health = try? JSONDecoder().decode(Health.self, from: read("health", 32_768)),
              health.phase == "active", health.independent, health.checked <= PrivateStore.now,
              PrivateStore.now - health.checked < 15_000_000_000 else { throw FileIssue.wrongWorkspace }
        cut = try WorkspaceCut.parse(read("homes", 262_144), login: registry.login)
        guard try read("guard", 128) == guardID else { throw FileIssue.wrongWorkspace }
    }

    func confirm(_ registry: Receivers, terminal: ProcessLife? = nil, alias: UInt32? = nil) throws {
        let fresh = try Self(registry)
        guard fresh.guardID == guardID, fresh.cut.selected == cut.selected else { throw FileIssue.wrongWorkspace }
        if let terminal {
            guard let alias, fresh.match(terminal) == alias else { throw FileIssue.wrongWorkspace }
        }
    }

    func match(_ life: ProcessLife) -> UInt32? {
        guard life.running(ProcessLife.ghosttyPath), let screen = try? DesktopEvidence.windows() else { return nil }
        return cut.match(life, visibleAliases: screen.filter { $0.pid == life.pid }.map(\.id))
    }
}

package enum DesktopEvidence {
    struct Window: Sendable {
        let pid: pid_t
        let id: UInt32
    }

    // No pixels, title, window sharing API or AX access. Exclude the narrow
    // parked strips a window manager can leave on a physical screen.
    static func windows() throws -> [Window] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                     kCGNullWindowID) as? [[String: Any]], list.count <= 8_192
        else { throw FileIssue.unreadable }
        var displays = [CGDirectDisplayID](repeating: 0, count: 32)
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(UInt32(displays.count), &displays, &count) == .success,
              count > 0, count < 32 else { throw FileIssue.unreadable }
        let frames = displays.prefix(Int(count)).map(CGDisplayBounds)
        return list.compactMap { item in
            guard item[kCGWindowLayer as String] as? Int == 0,
                  let pid = item[kCGWindowOwnerPID as String] as? pid_t,
                  let id = item[kCGWindowNumber as String] as? UInt32,
                  let rect = item[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: rect),
                  frames.contains(where: { $0.intersection(bounds).width >= 48 && $0.intersection(bounds).height >= 32 })
            else { return nil }
            return Window(pid: pid, id: id)
        }
    }

    static func main<T: Sendable>(_ read: @MainActor @Sendable () throws -> T) rethrows -> T {
        if Thread.isMainThread { return try MainActor.assumeIsolated { try read() } }
        return try DispatchQueue.main.sync { try MainActor.assumeIsolated { try read() } }
    }

    static func front() throws -> ProcessLife {
        try main {
            guard let app = NSWorkspace.shared.frontmostApplication, !app.isTerminated,
                  let identity = ProcessLife(app.processIdentifier) else { throw FileIssue.interrupted }
            return identity
        }
    }

    package static func witness(requireWindow: Bool = true) throws -> FileWitness {
        let owner = try front()
        let window = try windows().first { $0.pid == owner.pid }
        guard !requireWindow || window != nil else { throw FileIssue.interrupted }
        let count = main { NSPasteboard.general.changeCount }
        guard count >= 0, try front() == owner else { throw FileIssue.interrupted }
        let identity = (UInt64(owner.pid) << 32) | UInt64(window?.id ?? 0)
        return FileWitness(attention: identity, clipboard: UInt64(count))
    }
}
