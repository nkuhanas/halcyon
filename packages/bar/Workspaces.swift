import Foundation
import WorkspaceReports

// Ordinals are one-based positions in the same ordered display list as
// NSScreen.screens. Never sort the display numbers or infer home from location.
package struct Bank: Sendable, Equatable {
    package enum Style: String, Codable, Sendable {
        case focused, visible, occupied, empty, unknown, stale
    }
    package struct Slot: Sendable, Equatable {
        package let number: Int
        package let style: Style
        package init(_ number: Int, _ style: Style) {
            self.number = number
            self.style = style
        }
    }
    package let slots: [Slot]
    package let canNavigate: Bool
    package let occupancyFresh: Bool
    package init(slots: [Slot], canNavigate: Bool, occupancyFresh: Bool) {
        self.slots = slots
        self.canNavigate = canNavigate
        self.occupancyFresh = occupancyFresh
    }
    // This describes the current source of workspace data. A disconnected
    // or expired page never identifies a manager just by process presence.
    package static func source(native: Bool?, usable: Bool) -> String {
        guard usable, let native else { return "WM unavailable" }
        return native ? "Halcyon WM" : "AeroSpace"
    }

    package static let unavailable = Self(slots: [], canNavigate: false, occupancyFresh: false)
    package var stale: Self {
        Self(slots: slots.map { Slot($0.number, .stale) }, canNavigate: false, occupancyFresh: false)
    }
}

package enum RailIssue: String, Error, Sendable {
    case invalidTopology, malformed, alias, missingBank, conflict, old
}

// A report is indirect evidence. Only a fully observed owner bank can receive
// navigation gestures. Counts remain an independent hint even when all slots
// have rows. No window identities or names leave this boundary.
package struct Banks: Sendable, Equatable {
    package static let lifetime: UInt64 = 6_000_000_000
    package let byDisplay: [UInt32: Bank]
    package let placementAge: UInt64
    package let countAge: UInt64?
    private let expiration: UInt64

    package init(_ note: Publication, displays: [UInt32], maxAge: UInt64 = .max,
                 previous: Banks? = nil) throws {
        expiration = note.configured ? Watcher.ttl : Self.lifetime
        let maxAge = min(maxAge, expiration)
        let count = displays.count
        guard (1...64).contains(count), !displays.contains(0), Set(displays).count == count
        else { throw RailIssue.invalidTopology }
        guard note.placements.age < maxAge else { throw RailIssue.old }
        var seen = Set<String>()
        var owners: [Int: Int] = [:]
        var visible: [Int: Int] = [:]
        var focus: Int?
        for row in try note.entries() {
            let index = Int(row.ordinal) - 1
            guard displays.indices.contains(index), !row.label.isEmpty, row.label.utf8.count <= 512,
                  seen.insert(row.label).inserted else { throw RailIssue.alias }
            // Treat additional, internal and unnumbered visible workspaces as
            // outside the two banks. Do not map "01" onto the owner's "1".
            let number: Int
            if let n = Int(row.label), (1...20).contains(n), row.label == String(n) {
                owners[n] = index
                number = n
            } else { number = 0 }
            if row.visible {
                guard visible[index] == nil else { throw RailIssue.conflict }
                visible[index] = number
            }
            if row.focused {
                guard focus == nil, row.visible else { throw RailIssue.conflict }
                focus = number
            }
        }
        guard owners.count == 20 else { throw RailIssue.missingBank }
        guard focus != nil || note.configured else { throw RailIssue.conflict }
        var taken: Set<Int>?
        if let counts = note.occupancy, counts.age < maxAge, let tokens = try? Publication.countTokens(counts.data) {
            let numbers = tokens.compactMap { value -> Int? in
                guard let n = Int(value), String(n) == value, owners[n] != nil else { return nil }
                return n
            }
            if numbers.count == tokens.count { taken = Set(numbers) }
        }
        var output: [UInt32: Bank] = [:]
        for first in [1, 11] {
            let range = first..<(first + 10)
            guard let index = owners[first], range.allSatisfy({ owners[$0] == index }) else {
                throw RailIssue.conflict
            }
            let display = displays[index]
            // On one screen, use the visible numbered bank. An internal
            // workspace falls back to the first assigned bank on that screen.
            if let showing = visible[index], showing != 0 {
                if !range.contains(showing) { continue }
            } else if visible[index] == nil, note.configured, owners[1] == owners[11],
                      let prior = previous?.byDisplay[display]?.slots.first?.number {
                // Preserve the last page when an empty-slot hint expires.
                // This does not preserve a focus or visibility assertion.
                if first != prior { continue }
            } else if output[display] != nil { continue }
            let slots = range.map { number -> Bank.Slot in
                if focus == number { return Bank.Slot(number, .focused) }
                if visible[index] == number { return Bank.Slot(number, .visible) }
                guard let taken else { return Bank.Slot(number, .unknown) }
                return Bank.Slot(number, taken.contains(number) ? .occupied : .empty)
            }
            output[display] = Bank(slots: slots, canNavigate: true, occupancyFresh: taken != nil)
        }
        byDisplay = output
        placementAge = note.placements.age
        countAge = taken != nil ? note.occupancy?.age : nil
    }

    package func bank(_ id: UInt32, elapsed: UInt64) -> Bank {
        guard let bank = byDisplay[id] else { return .unavailable }
        guard elapsed < expiration - placementAge else { return bank.stale }
        guard let countAge, elapsed < expiration - countAge else {
            let unknown = bank.slots.map { slot in
                switch slot.style {
                case .occupied, .empty: return Bank.Slot(slot.number, .unknown)
                default: return slot
                }
            }
            return Bank(slots: unknown, canNavigate: true, occupancyFresh: false)
        }
        return bank
    }
}
