import Foundation

package enum KeyIssue: String, Error {
    case document, version, position, device, application, binding, output, action, profile, collision
}

package enum Layer: String, Codable, CaseIterable, Sendable {
    case control, alt, superKey, stream, remote, files

    var bit: UInt8 {
        switch self {
        case .control: 1
        case .alt: 2
        case .superKey: 4
        case .stream: 8
        case .remote: 16
        case .files: 32
        }
    }
    var physical: Bool { bit < Self.stream.bit }
}

/// Closed vocabulary. There is no script, executable, argument vector,
/// arbitrary event sequence or networking destination in a keyboard profile.
package enum KeyAction: Sendable, Equatable {
    package enum Capture: String, Sendable, CaseIterable { case still, full, gif, video, stop, clip, clipToggle }
    package enum Utility: String, Sendable, CaseIterable {
        case toggleCaps, launchOBS, toggleSleep, confirmRestart, pasteFiles, toggleLaptopScreen
    }
    case desktop(String), capture(Capture), utility(Utility), stream(remote: Bool)

    package var name: String {
        switch self {
        case .desktop(let route): "wm." + route
        case .capture(let mode): "capture." + mode.rawValue
        case .utility(let kind): kind.rawValue
        case .stream(let remote): remote ? "stream.remote" : "stream.local"
        }
    }

    package static func parse(_ name: String, routes: Set<String>) -> Self? {
        if name.hasPrefix("wm.") {
            let route = String(name.dropFirst(3))
            if routes.contains(route) { return .desktop(route) }
        }
        if name.hasPrefix("capture."), let mode = Capture(rawValue: String(name.dropFirst(8))) { return .capture(mode) }
        if let utility = Utility(rawValue: name) { return .utility(utility) }
        if name == "stream.local" || name == "stream.remote" { return .stream(remote: name == "stream.remote") }
        return nil
    }
}

/// A rule can group adjacent identical outputs. Grouping never changes
/// precedence. A desktop binding is identified by position in this checked
/// base revision so two identical-looking chords in different apps stay distinct.
package struct KeyRule: Codable, Equatable, Sendable {
    package let keys: [PhysicalKey]
    package let require, allow: [KeyModifier]?
    package let active, inactive: [Layer]?
    package let only, outside: [String]?
    package var emit: String
    package let add: [KeyModifier]?
    package let disarm: Bool?
}

package struct KeyboardMap: Codable, Equatable, Sendable {
    package struct Device: Codable, Equatable, Sendable {
        package let id: KeyDevice
        package let normalize: [String: PhysicalKey]

        /// What this keyboard's modifier keys send, below every app. In a password field macOS shows Halcyon no keys and
        /// holds back chords of Option and Shift alone, so there the Control layer must be Command already, and the Alt
        /// layer Control. A side stays as it is when two of its keys would then send the same.
        package var sent: [PhysicalKey: PhysicalKey] {
            let left = [59, 58, 55].map { PhysicalKey(code: $0) }, right = [62, 61, 54].map { PhysicalKey(code: $0) }
            var result: [PhysicalKey: PhysicalKey] = [:]
            for side in [left, right] {
                var moved: [PhysicalKey: PhysicalKey] = [:]
                for key in side {
                    let role = normalize[key.name] ?? key
                    if role == .f18 { moved[key] = side[2] }
                    else if !role.modifier.isDisjoint(with: [.leftCommand, .rightCommand]) { moved[key] = side[0] }
                    else if !role.modifier.isDisjoint(with: .options) { moved[key] = side[1] }
                }
                if Set(moved.values).count == 3 { result.merge(moved) { first, _ in first } }
            }
            return result.filter { $0.key != $0.value }
        }
    }
    package let version: Int
    package let devices: [Device]
    package let applications: [String: [String]]
    package var rules: [KeyRule]

    package static let byteLimit = 262_144

    package static func decode(_ data: Data) throws -> Self {
        guard (1...byteLimit).contains(data.count),
              let value = try? JSONDecoder().decode(Self.self, from: data),
              let original = try? JSONSerialization.jsonObject(with: data) as? NSDictionary,
              let normalized = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? NSDictionary,
              original == normalized else { throw KeyIssue.document }
        guard value.version == 1 else { throw KeyIssue.version }
        return value
    }

    package var positions: Int { rules.reduce(0) { $0 + $1.keys.count } }
}

package struct ApplicationMatch: Equatable, Sendable {
    let bits: UInt64
    package static let other = Self(bits: 0)
}

/// Resolve app selectors on activation. No regex, bundle walk or string
/// comparison belongs on the path from a key press to rule selection.
private enum Selector: Sendable {
    case exact(String), prefix(String), executable(String, String)

    init(_ text: String) throws {
        guard !text.isEmpty, text.utf8.count < 256, !text.contains("\0"), !text.contains("..") else {
            throw KeyIssue.application
        }
        if text.hasPrefix("~/") {
            let parts = text.dropFirst(2).split(separator: "*", omittingEmptySubsequences: false)
            guard parts.count == 2, parts[0].hasSuffix("/"), parts[1].hasPrefix("/"),
                  parts[0].count > 1, parts[1].count > 1 else { throw KeyIssue.application }
            self = .executable(String(parts[0]), String(parts[1]))
        } else {
            let wildcard = text.hasSuffix("*")
            let id = wildcard ? String(text.dropLast()) : text
            guard id.contains("."), id.allSatisfy({ $0.isLetter || $0.isNumber || ".-_".contains($0) }) else {
                throw KeyIssue.application
            }
            self = wildcard ? .prefix(id) : .exact(id)
        }
    }

    func matches(_ bundle: String?, _ relativePath: String?) -> Bool {
        switch self {
        case .exact(let name): bundle == name
        case .prefix(let prefix): bundle?.hasPrefix(prefix) == true
        case .executable(let start, let end):
            relativePath.map { $0.hasPrefix(start) && $0.hasSuffix(end) && $0.count >= start.count + end.count } == true
        }
    }
}

enum Behavior: Equatable, Sendable {
    case forward, suppress, hold(Layer, sends: PhysicalKey?), translate(PhysicalKey), invoke(KeyAction)
}

struct CompiledBinding: Sendable {
    let index: Int
    let need, allow, add: KeyFlags
    let either: [KeyFlags]
    let active, inactive: UInt8
    let only, outside: UInt64
    let behavior: Behavior
    let disarm: Bool

    func matches(_ layers: UInt8, _ flags: KeyFlags, _ app: ApplicationMatch) -> Bool {
        guard active & layers == active, inactive & layers == 0,
              only == 0 || only & app.bits != 0, outside & app.bits == 0,
              flags.isSubset(of: allow), flags.isSuperset(of: need) else { return false }
        for mask in either where flags.isDisjoint(with: mask) { return false }
        return true
    }

    func extras(_ flags: KeyFlags) -> KeyFlags {
        var remaining = flags.subtracting(need)
        for mask in either { remaining.subtract(mask) }
        return remaining.union(add)
    }

    init(_ rule: KeyRule, index: Int, groups: [String: UInt64], routes: Set<String>) throws {
        func mask(_ values: [String]?) throws -> UInt64 {
            var result: UInt64 = 0
            for value in values ?? [] {
                guard let bit = groups[value], result & bit == 0 else { throw KeyIssue.application }
                result |= bit
            }
            return result
        }
        func layers(_ values: [Layer]?) throws -> UInt8 {
            var result: UInt8 = 0
            for value in values ?? [] {
                guard result & value.bit == 0 else { throw KeyIssue.binding }
                result |= value.bit
            }
            return result
        }
        self.index = index
        only = try mask(rule.only)
        outside = try mask(rule.outside)
        active = try layers(rule.active)
        inactive = try layers(rule.inactive)
        guard outside & only == 0, active & inactive == 0, rule.only?.isEmpty != true,
              !rule.keys.isEmpty, rule.keys.count <= 128, Set(rule.keys).count == rule.keys.count else {
            throw KeyIssue.binding
        }
        var required: KeyFlags = [], accepted: KeyFlags = [], added: KeyFlags = []
        var alternatives: [KeyFlags] = []
        for modifier in rule.require ?? [] {
            let flags = modifier.flags
            guard modifier != .any, accepted.isDisjoint(with: flags) else { throw KeyIssue.binding }
            accepted.formUnion(flags)
            if flags.rawValue.nonzeroBitCount == 1 { required.formUnion(flags) }
            else { alternatives.append(flags) }
        }
        for modifier in rule.allow ?? [] { accepted.formUnion(modifier.flags) }
        for modifier in rule.add ?? [] {
            guard modifier.flags.rawValue.nonzeroBitCount == 1, added.isDisjoint(with: modifier.flags) else {
                throw KeyIssue.output
            }
            added.formUnion(modifier.flags)
        }
        need = required
        either = alternatives
        allow = accepted
        add = added
        disarm = rule.disarm ?? false
        let emit = rule.emit
        if emit == "pass" { behavior = .forward }
        else if emit == "block" { behavior = .suppress }
        else if emit.hasPrefix("hold."), let layer = Layer(rawValue: String(emit.dropFirst(5))), layer.physical {
            guard rule.keys.allSatisfy({ !$0.modifier.isEmpty || $0 == .caps || $0 == .f18 }) else { throw KeyIssue.binding }
            guard added.rawValue.nonzeroBitCount <= 1 else { throw KeyIssue.output }
            let sides = (54...63).map { PhysicalKey(code: $0) }
            behavior = .hold(layer, sends: added.isEmpty ? nil : sides.first { $0.modifier == added })
        } else if emit.hasPrefix("key."), let key = PhysicalKey(String(emit.dropFirst(4))),
                  key.code < 128, key != .caps {
            guard rule.keys.allSatisfy({ !$0.isButton && $0 != .media && $0 != .any }) else { throw KeyIssue.output }
            behavior = .translate(key)
        } else if let action = KeyAction.parse(emit, routes: routes) {
            switch action {
            case .stream(let remote):
                guard active & Layer.stream.bit != 0, only != 0,
                      (remote ? inactive : active) & Layer.remote.bit != 0 else { throw KeyIssue.action }
            case .utility(.pasteFiles):
                guard active & Layer.files.bit != 0, disarm, only != 0 else { throw KeyIssue.action }
            default: break
            }
            guard rule.keys.allSatisfy({ $0 != .any && $0 != .media }) else { throw KeyIssue.action }
            behavior = .invoke(action)
        } else { throw KeyIssue.action }
        if !added.isEmpty {
            switch behavior {
            case .forward, .translate, .hold: break
            default: throw KeyIssue.output
            }
        }
    }
}

/// Compile once into position-specific candidate lists. Wildcards have
/// their original ordinal and never capture media or pointer input.
package struct KeyPlan: Sendable {
    private let devices: [KeyDevice: [PhysicalKey: PhysicalKey]]
    private let selectors: [(UInt64, [Selector])]
    private let byKey: [PhysicalKey: [CompiledBinding]]
    private let fallback: [CompiledBinding]
    package let routes: Set<String>

    package init(_ map: KeyboardMap, routes: Set<String>) throws {
        guard map.version == 1, (1...2048).contains(map.positions), map.applications.count <= 32,
              map.devices.count <= 32 else { throw KeyIssue.document }
        var remaps: [KeyDevice: [PhysicalKey: PhysicalKey]] = [:]
        for device in map.devices {
            guard device.id.vendor != 0, device.id.product != 0, remaps[device.id] == nil,
                  (1...16).contains(device.normalize.count) else { throw KeyIssue.device }
            var changes: [PhysicalKey: PhysicalKey] = [:]
            for (name, value) in device.normalize {
                guard let physical = PhysicalKey(name), !physical.modifier.isEmpty,
                      !value.modifier.isEmpty || value == .f18 else { throw KeyIssue.device }
                changes[device.sent[physical] ?? physical] = value
            }
            for (physical, sent) in device.sent where device.normalize[physical.name] == nil { changes[sent] = physical }
            remaps[device.id] = changes
        }
        devices = remaps
        var groups: [String: UInt64] = [:]
        var selectors: [(UInt64, [Selector])] = []
        for name in map.applications.keys.sorted() {
            guard let items = map.applications[name], (1...32).contains(items.count), !name.isEmpty,
                  name.utf8.count <= 48 else { throw KeyIssue.application }
            let bit = UInt64(1) << groups.count
            groups[name] = bit
            selectors.append((bit, try items.map(Selector.init)))
        }
        self.selectors = selectors
        var index: [PhysicalKey: [CompiledBinding]] = [:]
        var wildcard: [CompiledBinding] = []
        var actions = Set<String>()
        for (n, rule) in map.rules.enumerated() {
            let binding = try CompiledBinding(rule, index: n, groups: groups, routes: routes)
            if case .invoke(.desktop(let route)) = binding.behavior { actions.insert(route) }
            for key in rule.keys {
                if key == .any { wildcard.append(binding) }
                else { index[key, default: []].append(binding) }
            }
        }
        guard wildcard.count <= 16 else { throw KeyIssue.binding }
        for (key, values) in index {
            guard values.count <= 128 else { throw KeyIssue.binding }
            if !key.isButton && key != .media {
                index[key] = (values + wildcard).sorted { $0.index < $1.index }
            }
        }
        byKey = index
        fallback = wildcard
        self.routes = actions
    }

    /// Ordinary keys that some rule turns into an action.
    var actionKeys: [PhysicalKey] {
        byKey.filter { key, rules in
            key.ordinary && rules.contains { if case .invoke = $0.behavior { true } else { false } }
        }.map(\.key)
    }

    /// The key that `position` stands for, where `position` is what the keyboard sends.
    package func normalize(_ position: PhysicalKey, device: KeyDevice?) -> PhysicalKey {
        if let device, let key = devices[device]?[position] { return key }
        return position
    }

    package func match(bundle: String?, homeRelativePath: String? = nil) -> ApplicationMatch {
        var bits: UInt64 = 0
        for (bit, items) in selectors where items.contains(where: { $0.matches(bundle, homeRelativePath) }) {
            bits |= bit
        }
        return ApplicationMatch(bits: bits)
    }

    package func permitsPicker(_ app: ApplicationMatch) -> Bool {
        byKey.values.contains { rules in
            rules.contains { $0.behavior == .invoke(.utility(.pasteFiles))
                && $0.only & app.bits != 0 && $0.outside & app.bits == 0 }
        }
    }

    func resolve(_ key: PhysicalKey, flags: KeyFlags, layers: UInt8, app: ApplicationMatch) -> CompiledBinding? {
        let list = byKey[key] ?? (key.isButton || key == .media ? [] : fallback)
        return list.first { $0.matches(layers, flags, app) }
    }
}
