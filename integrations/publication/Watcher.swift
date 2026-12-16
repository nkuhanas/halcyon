import Darwin
import DesktopCore
import Foundation

// The WM's existing watcher sees one row per leaf, not one per workspace.
// Infer *only* empty-slot destinations using the owner's two-bank policy.
// Don't turn its optional, later focus event into a renewal of the table.
package struct Watcher: Sendable {
    private struct Flags: Equatable, Sendable {
        let screen: Int
        let visible, focused: Bool
    }
    private struct Event: Sendable {
        let tick: UInt64
        let label: String
        let age: UInt64
    }

    private let states: [String: Flags]
    private let arrival: Event?
    private let leaves: [(String, UInt32?, Int32)]
    package let age: UInt64
    package let tick: UInt64
    package var focusTick: UInt64 { arrival?.tick ?? 0 }
    // The watcher runs on events and at most 15 seconds apart when healthy.
    // Allow two seconds for its bounded query and four for focus repair.
    package static let ttl: UInt64 = 21_000_000_000

    private static func lines(_ data: Data, limit: Int) throws -> [Substring] {
        guard data.count <= 1_048_576, data.last == 10,
              let string = String(data: data, encoding: .utf8) else { throw Reason.malformed }
        let result = string.dropLast().split(separator: "\n", maxSplits: limit, omittingEmptySubsequences: false)
        guard (1...limit).contains(result.count) else { throw Reason.outputLimit }
        return result
    }

    private static func number<T: FixedWidthInteger>(_ text: Substring) throws -> T {
        guard let value = T(text), value > 0, String(value) == text else { throw Reason.malformed }
        return value
    }

    private static func owner(_ label: String) -> Int? {
        guard let n = Int(label), (1...20).contains(n), String(n) == label else { return nil }
        return n
    }

    private static func label(_ value: Substring) throws -> String {
        let s = String(value)
        guard s == "other" || s == "0" || owner(s) != nil ||
              (s.hasPrefix("solo") && owner(String(s.dropFirst(4))) != nil)
        else { throw Reason.malformed }
        return s
    }

    package init(_ files: Publication.Inputs, nowUS: UInt64 = clock_gettime_nsec_np(CLOCK_MONOTONIC) / 1_000) throws {
        let rows = try Self.lines(files.table.data, limit: 16_385)
        let header = rows[0].split(separator: "\t", omittingEmptySubsequences: false)
        guard header.count == 2, header[0] == "rail-v1" else { throw Reason.malformed }
        tick = try Self.number(header[1])
        func ageOf(_ time: UInt64, _ file: Publication.File) throws -> UInt64 {
            guard time <= nowUS, nowUS - time <= UInt64.max / 1_000 else { throw Reason.outOfOrder }
            return max((nowUS - time) * 1_000, file.age)
        }
        age = try ageOf(tick, files.table)
        if let file = files.focus {
            let parts = try Self.lines(file.data, limit: 1)[0].split(separator: "\t", omittingEmptySubsequences: false)
            guard parts.count == 2 else { throw Reason.malformed }
            let start: UInt64 = try Self.number(parts[0])
            // A focus hint from a previous boot can outlive its process.
            if start <= nowUS, let age = try? ageOf(start, file), age < Self.ttl {
                arrival = Event(tick: start, label: try Self.label(parts[1]), age: age)
            } else { arrival = nil }
        } else { arrival = nil }

        var windows: [(String, UInt32?, Int32)] = []
        var facts: [String: Flags] = [:]
        var ids = Set<UInt32>()
        for row in rows.dropFirst() {
            let parts = row.split(separator: "\t", omittingEmptySubsequences: false)
            guard parts.count == 6, let visible = Bool(String(parts[2])), let focused = Bool(String(parts[3])),
                  !focused || visible else { throw Reason.malformed }
            let label = try Self.label(parts[0])
            let screen: Int = try Self.number(parts[1])
            let flags = Flags(screen: screen, visible: visible, focused: focused)
            let key = label == "other" ? "other.\(screen).\(visible)" : label
            guard facts[key] == nil || facts[key] == flags else { throw Reason.inconsistentAssignment }
            facts[key] = flags
            let pid: Int32 = try Self.number(parts[5])
            let id: UInt32? = parts[4] == "NULL-WINDOW-ID" ? nil : try Self.number(parts[4])
            if let id, !ids.insert(id).inserted { throw Reason.duplicateIdentity }
            if Self.owner(label) != nil { windows.append((label, id, pid)) }
        }
        leaves = windows
        states = facts
    }

    // Import hints for an explicit handoff only. Require the original PID
    // and alias on every numbered row. A caller must still independently
    // join a fresh process lifetime, native handle and screen evidence.
    package func candidates() throws -> [(slot: Int, number: UInt32, pid: Int32)] {
        guard age < Self.ttl, !leaves.isEmpty,
              states.keys.allSatisfy({ Self.owner($0) != nil }) else { throw Reason.unconfirmedWindow }
        return try leaves.map { label, alias, pid in
            guard let alias, let slot = Self.owner(label) else { throw Reason.unconfirmedWindow }
            return (slot, alias, pid)
        }
    }

    // Each empty slot follows its bank. Occupied slots must agree first.
    // Without evidence of a second bank, only infer the ordinary main +
    // secondary order. Do not guess for an unobserved third display.
    package func project(screenCount: Int, builtIn: Int?, live: [UInt32: Int32]?) throws -> Publication {
        guard (1...64).contains(screenCount), builtIn.map({ (1...screenCount).contains($0) }) ?? true
        else { throw Reason.missingDisplay }
        var assignments: [Int: Int] = [:]
        var visible: [Int: String] = [:]
        var focused: String?
        for (label, flags) in states {
            guard flags.screen <= screenCount else { throw Reason.inconsistentAssignment }
            if let n = Self.owner(label) {
                let bank = (n - 1) / 10
                if let prior = assignments[bank], prior != flags.screen { throw Reason.inconsistentAssignment }
                assignments[bank] = flags.screen
            }
            if flags.visible {
                guard visible[flags.screen] == nil else { throw Reason.inconsistentAssignment }
                visible[flags.screen] = label
            }
            if flags.focused {
                guard focused == nil else { throw Reason.ambiguousFocus }
                focused = label
            }
        }
        let first = builtIn ?? 1
        guard assignments[0] == nil || assignments[0] == first else { throw Reason.inconsistentAssignment }
        let second: Int
        if screenCount == 1 { second = 1 }
        else if let observed = assignments[1] { second = observed }
        else if screenCount == 2 && first == 1 { second = 2 }
        else { throw Reason.missingSlot }
        func destination(_ n: Int) -> Int { n <= 10 ? first : second }

        var placementAge = age
        if let event = arrival, event.tick > tick || focused == nil {
            // On an empty table there is no row for an empty focused space.
            // A newer event supersedes the older view of its own display only.
            if let n = Self.owner(event.label) {
                let target = destination(n)
                if event.tick > tick || (states[event.label] == nil && visible[target] == nil) {
                    focused = event.label
                    visible[target] = event.label
                    placementAge = max(age, event.age)
                }
            } else if event.tick > tick {
                // Unknown assignment cannot displace either numbered bank safely.
                throw Reason.ambiguousFocus
            }
        }

        var text = ""
        func append(_ label: String, _ index: Int) {
            text += "\(label)\t\(index)\t\(visible[index] == label)\t\(focused == label)\n"
        }
        for n in 1...20 { append(String(n), destination(n)) }
        for key in states.keys.sorted() where Self.owner(key) == nil {
            if let state = states[key] { append(key, state.screen) }
        }
        let summary: Publication.File?
        if let live, !live.isEmpty, leaves.allSatisfy({ $0.1 != nil }) {
            var tokens = " "
            for (label, id, pid) in leaves {
                // Parked windows count. A missing native ID or reused ID
                // cannot establish occupancy on behalf of its original owner.
                if let id, live[id] == pid { tokens += "\(label) " }
            }
            summary = Publication.File(Data((tokens + "\n").utf8), age: age)
        } else { summary = nil }
        return Publication(.init(Data(text.utf8), age: placementAge), counts: summary, configured: true)
    }
}
