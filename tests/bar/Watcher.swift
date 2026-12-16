import Foundation
import NativeBar
import WorkspaceReports

extension Checks {
    static func watcher() throws {
        let start: UInt64 = 10_000_000
        let sample = """
        9\t1\ttrue\ttrue\t40\t400
        9\t1\ttrue\ttrue\t41\t401
        1\t1\tfalse\tfalse\t42\t402
        14\t2\ttrue\tfalse\t43\t403
        solo9\t1\tfalse\tfalse\t44\t404
        """
        let live: [UInt32: Int32] = [40:400, 41:401, 42:402, 43:403, 44:404]
        func report(_ rows: String, hint: String? = nil, age: UInt64 = 0,
                    tick: UInt64 = 10_000_000) throws -> Watcher {
            let body = "rail-v1\t\(tick)\n" + (rows.isEmpty ? "" : rows + "\n")
            let focus = hint.map { Publication.File(Data(($0 + "\n").utf8), age: 0) }
            return try Watcher(.init(table: .init(Data(body.utf8), age: age), focus: focus), nowUS: start + 100)
        }
        let evidence = try report(sample)
        let projected = try evidence.project(screenCount: 2, builtIn: 1, live: live)
        let banks = try Banks(projected, displays: [40, 1])
        let first = banks.bank(40, elapsed: 0)
        let second = banks.bank(1, elapsed: 0)
        try expect(first.occupancyFresh && second.occupancyFresh && first.slots[8].style == .focused &&
                   first.slots[0].style == .occupied && second.slots[3].style == .visible, "native+parked")
        try expect(try Publication.countTokens(projected.occupancy!.data) == ["9", "9", "1", "14"],
                   "internal leaf or lost sibling")
        let edited = try report(sample, hint: "10000001\t17").project(screenCount: 2, builtIn: 1, live: [42: 99])
        let fast = try Banks(edited, displays: [40, 1])
        try expect(fast.bank(1, elapsed: 0).slots[6].style == .focused &&
                   fast.bank(40, elapsed: 0).slots[8].style == .visible &&
                   fast.bank(40, elapsed: 0).slots[0].style == .empty, "interleaved focus or reused ID")
        let older = try report(sample, hint: "9999999\t17").project(screenCount: 2, builtIn: 1, live: live)
        try expect(older.placements.data == projected.placements.data, "earlier hint beat later table")
        let empty = try report("", hint: "9999999\t18").project(screenCount: 1, builtIn: nil, live: live)
        let folded = try Banks(empty, displays: [4]).bank(4, elapsed: 0)
        try expect(folded.slots[7] == Bank.Slot(18, .focused), "empty second bank")
        let nothing = try report("").project(screenCount: 1, builtIn: 1, live: nil)
        let prior = try Banks(empty, displays: [4])
        let stillFolded = try Banks(nothing, displays: [4], previous: prior).bank(4, elapsed: 0)
        try expect(stillFolded.slots.first?.number == 11 && stillFolded.slots.allSatisfy { $0.style == .unknown },
                   "expired empty-space hint reset the bank or invented focus")
        let bare = try Banks(nothing, displays: [8], previous: prior).bank(8, elapsed: 0)
        try expect(bare.slots.first?.number == 1, "bank carried across display loss")
        try expect(bare.slots.allSatisfy { $0.style == .unknown }, "fabricated occupancy or attention")
        let unavailable = try report("1\t1\ttrue\ttrue\tNULL-WINDOW-ID\t99")
        try expect(try unavailable.project(screenCount: 1, builtIn: nil, live: live).occupancy == nil,
                   "opaque identity guessed")
        try expect(banks.bank(40, elapsed: 16_000_000_000).canNavigate, "ordinary 15-second repair")
        try expect(!banks.bank(40, elapsed: Watcher.ttl - evidence.age).canNavigate, "equality expiry")
        try refusal { _ = try Banks(projected, displays: [40, 1], maxAge: evidence.age) }
        try refusal {
            let note = try report(sample, hint: "10000001\t17", age: Watcher.ttl)
            _ = try Banks(note.project(screenCount: 2, builtIn: 1, live: live), displays: [40, 1])
        }
        try refusal { _ = try evidence.project(screenCount: 1, builtIn: nil, live: live) }
        try refusal { _ = try evidence.project(screenCount: 2, builtIn: 2, live: live) }
        try refusal { _ = try report("").project(screenCount: 3, builtIn: 1, live: live) }
        try refusal { _ = try report(sample, tick: start + 200) }
        for extra in ["", "2\t2\ttrue\tfalse\t45\t1", "9\t1\tfalse\tfalse\t45\t1",
                      "01\t1\ttrue\ttrue\t45\t20", "2\t1\tfalse\tfalse\t40\t401",
                      "3\t1\tfalse\ttrue\t45\t1", "11\t2\ttrue\ttrue\t45\t1",
                      "other\t2\tfalse\tfalse\t45\t0", "1\t2\tyes\tno\t45\t1",
                      "1\t2\ttrue\ttrue\t45\t1\t2"] {
            try refusal {
                _ = try report(sample + "\n" + extra).project(screenCount: 2, builtIn: 1, live: live)
            }
        }
        print("PASS · passive watcher, same-reply counts, focus races, stale/empty/folded banks, identity and topology")
    }
}
