import Foundation
import SystemMeters

package enum BarError: String, Error, CustomStringConvertible {
    case unsupported = "Expected SketchyBar 2.24.0 and the five original meter scripts. Nothing else can take their place."
    case mismatch = "Bar ownership changed. Inspect status before retrying."
    case busy = "A meter update is still running. Try again in a moment."
    case invalid = "Malformed or incomplete response from SketchyBar."
    case failed = "SketchyBar did not confirm the request."
    case timeout = "SketchyBar timed out."
    case storage = "The private trial directory or CPU sample could not be verified."
    case unready = "Missing a required sensor reading. The trial cannot start."
    case rolledBack = "The handoff failed. Original callbacks verified."
    case recovery = "Rollback could not be verified. Run tools/meters.sh status, then tools/meters.sh stop."
    case usage = "Usage: halcyon-meters sample [--json] | status [--json] | start [1..240 minutes] | stop"
    package var description: String { rawValue }
}

package struct Trial: Equatable, Codable, Sendable {
    package let id: UUID
    package let end: UInt64

    package init(id: UUID, end: UInt64) {
        self.id = id
        self.end = end
    }

    package func live(at now: UInt64) -> Bool {
        now < end && end - now <= 240 * 60 * 1_000_000_000
    }
}

// The only supported predecessor is the owner's existing, unedited five-item
// profile. Rollback reconstructs it from constants, never from a saved command.
package struct Profile: Sendable {
    let plugins, directory: String

    package init(home: String, directory: String) throws {
        // Callback text is interpreted by SketchyBar's sh. Restrict every
        // path component before constructing it. No arbitrary script input.
        for path in [home, directory] {
            guard path.utf8.count < 512, path.hasPrefix("/"), !path.contains("//"),
                  !path.split(separator: "/").contains(where: { $0 == ".." || $0 == "." }),
                  path.utf8.allSatisfy({ c in
                      (48...57).contains(c) || (65...90).contains(c) || (97...122).contains(c)
                          || [45, 46, 47, 95].contains(c)
                  }) else { throw BarError.storage }
        }
        plugins = home + "/.config/sketchybar/plugins"
        self.directory = directory
    }

    package func original(_ meter: Meter) -> String { "\(plugins)/\(meter.rawValue).sh" }
    package func helper(_ trial: Trial) -> String { "\(directory)/halcyon-meters-\(trial.id.uuidString)" }
    package func callback(_ trial: Trial) -> String {
        "exec \(helper(trial)) pulse \(trial.id.uuidString) \(trial.end)"
    }

    // Reconstruct a lease even if its cache file or the original checkout
    // disappeared. Exact equality excludes other scripts and appended arguments.
    package func owner(_ command: String) -> Trial? {
        let parts = command.split(separator: " ")
        guard parts.count == 5, let id = UUID(uuidString: String(parts[3])), let end = UInt64(parts[4])
        else { return nil }
        let trial = Trial(id: id, end: end)
        return callback(trial) == command ? trial : nil
    }

    package func matches(_ item: BarItem, trial: Trial? = nil, originalRate: Bool = false) -> Bool {
        let meter = item.name
        return item.scripting.script == (trial.map(callback) ?? original(meter))
            && item.scripting.update_freq == (trial == nil || originalRate ? meter.originalInterval : meter.trialInterval)
            && item.scripting.updates == "when_shown" && item.scripting.update_mask == meter.mask
            && item.scripting.click_script == "(null)" && item.type == "item" && item.geometry.drawing == "on"
    }
}

extension Meter {
    var originalInterval: Int {
        switch self {
        case .cpu, .memory: 2
        case .disk: 5
        case .clock, .battery: 30
        }
    }

    // One visible driver. The original power and wake notifications still
    // invoke this same callback even when routine updates are disabled.
    var trialInterval: Int { self == .cpu ? 2 : 0 }

    var mask: UInt64 {
        switch self {
        case .battery: 16_392
        case .clock: 8
        default: 0
        }
    }
}

package struct BarItem: Decodable, Equatable, Sendable {
    package struct Script: Decodable, Equatable, Sendable {
        package let script, click_script, updates: String
        package let update_freq: Int
        package let update_mask: UInt64
    }

    package struct Value: Decodable, Equatable, Sendable {
        package let value, color: String
        func matches(_ label: Label) -> Bool { value == label.text && color == label.color.rawValue }
    }

    package struct Geometry: Decodable, Equatable, Sendable {
        package let drawing: String
    }

    package let type: String
    package let geometry: Geometry
    package let name: Meter
    package let scripting: Script
    package let label: Value
}

// A single --query batch returns adjacent JSON objects. Only split complete
// top-level objects. Let JSONDecoder validate actual values and syntax.
package enum Replies {
    package static let limit = 64 * 1024

    package static func decode(_ data: Data, expecting names: [Meter]) throws -> [BarItem] {
        let decoder = JSONDecoder()
        return try frames(data, count: names.count).enumerated().map { index, frame in
            guard let row = try? decoder.decode(BarItem.self, from: frame), row.name == names[index],
                  row.scripting.script.utf8.count <= 2048, row.label.value.utf8.count <= 128
            else { throw BarError.invalid }
            return row
        }
    }

    static func frames(_ data: Data, count: Int) throws -> [Data] {
        guard !data.isEmpty, data.count <= limit, (1...5).contains(count) else { throw BarError.invalid }
        var rows: [Data] = []
        var depth = 0, start = data.startIndex
        var quoted = false, escaped = false
        for index in data.indices {
            let byte = data[index]
            if depth == 0 {
                if byte == 32 || byte == 9 || byte == 10 || byte == 13 { continue }
                guard byte == 123, rows.count < count else { throw BarError.invalid }
                start = index
            }
            if escaped { escaped = false; continue }
            if quoted && byte == 92 { escaped = true; continue }
            if byte == 34 { quoted.toggle(); continue }
            if quoted { continue }
            if byte == 123 || byte == 91 { depth += 1 }
            if byte == 125 || byte == 93 { depth -= 1 }
            guard (0...32).contains(depth) else { throw BarError.invalid }
            if depth == 0 {
                rows.append(data[start...index])
            }
        }
        guard depth == 0 && rows.count == count else { throw BarError.invalid }
        return rows
    }
}
