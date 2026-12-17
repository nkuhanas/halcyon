import Darwin
import DesktopProfile
import Foundation
import KeyboardPolicy

/// The base map is a private, versioned import. Settings can rearrange the
/// existing actions without inserting higher-priority catch-alls. Swapping a
/// pair moves every alias, including application-specific equivalents.
package struct KeyboardPreferences: Equatable, Sendable {
    package let profile, base, revision: String
    package let defaults: KeyboardMap
    package let routes: Set<String>
    package private(set) var replacements: [String: String]

    private var editable: Set<String> {
        Set(defaults.rules.map(\.emit).filter { value in value.hasPrefix("wm.") || value.hasPrefix("capture.") })
    }

    package init(_ data: Data, profile: String, routes: Set<String>,
                 revision: String = "", changes: [String: String] = [:]) throws {
        self.profile = profile
        self.routes = routes
        self.revision = revision
        self.base = ProfileSnapshot.digest(data)
        self.defaults = try KeyboardMap.decode(data)
        self.replacements = changes
        let keys = Set(changes.keys)
        guard keys.isSubset(of: editable), keys == Set(changes.values), changes.allSatisfy({ $0 != $1 }) else {
            throw KeyIssue.collision
        }
        _ = try KeyPlan(defaults, routes: routes)
    }

    package var current: KeyboardMap {
        var map = defaults
        if replacements.isEmpty { return map }
        for i in map.rules.indices {
            if let value = replacements[map.rules[i].emit] { map.rules[i].emit = value }
        }
        return map
    }

    package var actions: [String] { editable.sorted { $0.localizedStandardCompare($1) == .orderedAscending } }

    package mutating func swap(_ a: String, _ b: String) throws {
        let included = editable
        guard included.contains(a), included.contains(b), a != b else { throw KeyIssue.action }
        let one = replacements.first { $0.value == a }?.key ?? a
        let two = replacements.first { $0.value == b }?.key ?? b
        replacements[one] = one == b ? nil : b
        replacements[two] = two == a ? nil : a
    }

    package mutating func reset() { replacements.removeAll() }
}

/// Completed WM admissions only. Keep durations in memory and publish only
/// the last 256 requests' aggregate. No keys, routes or event timestamps.
package struct AdmissionWindow: Sendable {
    package struct Summary: Codable, Equatable, Sendable {
        package let count: Int
        package let p50US, maxUS: UInt64
        package let p95US, p99US: UInt64?
    }

    private static let capacity = 256
    private var samples: [UInt64] = []
    private var cursor = 0

    package init() { samples.reserveCapacity(Self.capacity) }

    package mutating func add(nanoseconds: UInt64) {
        if samples.count < Self.capacity { samples.append(nanoseconds / 1_000) }
        else { samples[cursor] = nanoseconds / 1_000 }
        cursor = (cursor + 1) % Self.capacity
    }

    package var summary: Summary? {
        let sorted = samples.sorted(), count = sorted.count
        guard count > 0 else { return nil }
        func percentile(_ p: Int) -> UInt64 { sorted[(p * count - 1) / 100] }
        return Summary(count: count, p50US: percentile(50), maxUS: sorted[count-1],
                       p95US: count >= 20 ? percentile(95) : nil,
                       p99US: count >= 100 ? percentile(99) : nil)
    }
}

package struct KeyboardReport: Codable, Equatable, Sendable {
    package enum Mode: String, Codable, Sendable {
        case inactive, preparing, ready, incumbent, suspended, unavailable, interrupted
        case access, mapping, unrecognized, invalid, bypass, waiting
    }

    let pid: pid_t
    let birth: UInt64
    package let profile: String
    package let revision: String
    package var mode: Mode
    package var devices = 0
    package var external = 0
    package var connected = false
    package var pending: UInt64 = 0
    package var admission: AdmissionWindow.Summary?
    package var admitted: UInt64 = 0
    package var refused: UInt64 = 0
    package var uncertain: UInt64 = 0
    package var utilityFailures: UInt64 = 0
    package var interrupted: UInt64 = 0
    package var stream = false
    // Correlate an acknowledgement to this launch, even if the previous
    // client left a "remote" receipt queued. No process address is exposed.
    package var streamTicket: UUID?
    package var remote = false

    package init(profile: String, revision: String, mode: Mode) {
        pid = getpid()
        birth = PointerStatus.birth(of: pid)
        self.profile = profile
        self.revision = revision
        self.mode = mode
    }
}

private struct Edits: Codable {
    let base: String
    let changes: [String: String]
}

extension PointerStore {
    package func guardKeys() throws -> Int32 { try lock("keyboard-guard.lock") }

    private func keyBase(_ id: String) throws -> URL {
        _ = try file(id)
        return folder.appendingPathComponent("keyboard-" + id + ".json")
    }

    private func edits(_ id: String) -> URL { folder.appendingPathComponent("keys-" + id + ".json") }

    package func keyboard(_ id: String, routes: Set<String>) throws -> KeyboardPreferences? {
        guard let data = try bytes(keyBase(id), limit: KeyboardMap.byteLimit) else { return nil }
        guard let changes = try bytes(edits(id)) else {
            return try KeyboardPreferences(data, profile: id, routes: routes)
        }
        let image = try JSONDecoder().decode(Edits.self, from: changes)
        let current = ProfileSnapshot.digest(data)
        return try KeyboardPreferences(data, profile: id, routes: routes, revision: ProfileSnapshot.digest(changes),
                                       changes: image.base == current ? image.changes : [:])
    }

    package func installKeyboard(_ data: Data, id: String, routes: Set<String>) throws -> KeyboardPreferences {
        let lease = try lock("keyboard.lock")
        defer { close(lease) }
        let candidate = try KeyboardPreferences(data, profile: id, routes: routes)
        try write(data, to: keyBase(id), limit: KeyboardMap.byteLimit)
        guard let installed = try keyboard(id, routes: routes), installed.base == candidate.base else {
            throw PointerFailure.conflict
        }
        return installed
    }

    package func saveKeyboard(_ draft: KeyboardPreferences) throws -> KeyboardPreferences {
        let lease = try lock("keyboard.lock")
        defer { close(lease) }
        guard let old = try keyboard(draft.profile, routes: draft.routes),
              draft.base == old.base, draft.revision == old.revision else { throw PointerFailure.conflict }
        _ = try KeyPlan(draft.current, routes: draft.routes)
        let data = try JSONEncoder().encode(Edits(base: draft.base, changes: draft.replacements))
        try write(data, to: edits(draft.profile))
        guard let saved = try keyboard(draft.profile, routes: draft.routes), saved.replacements == draft.replacements
        else { throw PointerFailure.conflict }
        return saved
    }

    package func enrollKeyboard(_ id: String, routes: Set<String>, enabled: Bool) throws {
        let lease = try lock("keyboard.lock")
        defer { close(lease) }
        let file = folder.appendingPathComponent(ProfileSnapshot.keyboardMarker)
        if enabled {
            guard try keyboard(id, routes: routes) != nil else { throw KeyIssue.profile }
            try write(Data(id.utf8), to: file)
        } else if try bytes(file) == Data(id.utf8) {
            guard unlink(file.path) == 0 || errno == ENOENT else { throw PointerFailure.storage }
        }
    }

    package func publishKeyboard(_ state: KeyboardReport) throws {
        try write(JSONEncoder().encode(state), to: folder.appendingPathComponent("keyboard.status.json"))
    }

    package func keyboardStatus() -> KeyboardReport? {
        guard let data = try? bytes(folder.appendingPathComponent("keyboard.status.json")),
              let value = try? JSONDecoder().decode(KeyboardReport.self, from: data),
              value.pid > 1, value.birth > 0, PointerStatus.birth(of: value.pid) == value.birth else { return nil }
        return value
    }
}

package struct StreamOwner: Codable, Sendable, Equatable {
    package let pid: pid_t
    let birth: UInt64
    package let ticket: UUID?
    package var remote: Bool
    package var live: Bool { pid > 1 && birth > 0 && PointerStatus.birth(of: pid) == birth }
    package init(parent: pid_t) {
        pid = parent
        ticket = UUID()
        birth = PointerStatus.birth(of: pid)
        remote = true
    }
}

extension PointerStore {
    private var streamFile: URL { folder.appendingPathComponent("stream-owner.json") }

    package func streamOwner() throws -> StreamOwner? {
        guard let data = try bytes(streamFile) else { return nil }
        let owner = try JSONDecoder().decode(StreamOwner.self, from: data)
        return owner.live ? owner : nil
    }

    package func stream(_ owner: StreamOwner, active: Bool, switching: Bool = false) throws {
        let lease = try lock("stream.lock")
        defer { close(lease) }
        let existing = try streamOwner()
        guard owner.live, !switching || existing != nil else { throw PointerFailure.conflict }
        if let existing {
            guard owner.pid == existing.pid, owner.birth == existing.birth,
                  !active || owner.ticket == existing.ticket else { throw PointerFailure.conflict }
        }
        if active { try write(JSONEncoder().encode(owner), to: streamFile) }
        else if unlink(streamFile.path) != 0 && errno != ENOENT { throw PointerFailure.storage }
    }

    package func armSelection(change: Int) throws {
        guard change >= 0 else { throw PointerFailure.invalid }
        try write(Data(String(change).utf8), to: folder.appendingPathComponent("file-selection"))
    }

    package func consumeSelection() -> Int? {
        let file = folder.appendingPathComponent("file-selection")
        guard let data = try? bytes(file, limit: 24), unlink(file.path) == 0 else { return nil }
        return Int(String(decoding: data, as: UTF8.self))
    }
}

/// Byte-pinned migration helpers. Only referenced after an explicit chord.
/// The profile cannot supply paths, script text or command arguments.
package enum KeyHelper: String, CaseIterable {
    case restart = "restart-mac.sh"
    case picker = "chooser.applescript"
    case row = "click-open-panel-row.js"

    package var digest: String {
        switch self {
        case .restart: "04a98a4f97fd712d323b3e77dc5fdbb3fa09e91dd20145d754931774f1e24ad3"
        case .picker: "0d2313f2911c09b199f994a9c8e16f30a5168773c71c803bfc59edcb6ae7c113"
        case .row: "86784dcfeb8203905428168a64017f8034d59773352a06e30013a872049c72ee"
        }
    }

    package func location(in store: PointerStore) throws -> String {
        let file = store.folder.appendingPathComponent(rawValue)
        guard let bytes = try store.bytes(file), ProfileSnapshot.digest(bytes) == digest else { throw KeyIssue.action }
        return file.path
    }
}
