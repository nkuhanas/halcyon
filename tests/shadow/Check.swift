import DesktopCore
import Foundation
import ShadowPlanning
import WindowInventory
import WindowPlanner

struct Failure: Error { let message: String }

func expect(_ ok: @autoclosure () -> Bool, _ why: String, line: Int = #line) throws {
    if !ok() { throw Failure(message: "L\(line) · \(why)") }
}

let now: Tick = 1_000_000_000

struct Sweep {
    var reducer = InventoryReducer(session: SessionID("shadow.check"))
    var data = InventoryFixture.evidence()
    var time: Tick { data.sampledAt }

    mutating func publish(_ plan: inout ShadowSession) throws {
        let ok = reducer.commit(data, stamp: reducer.next!, at: time)
        try expect(ok, "invalid test sweep")
        plan.observe(reducer.snapshot, at: time)
        data.sampledAt += 1
    }
}

func checked(_ snapshot: InventorySnapshot, slot: Int = 9) throws -> ShadowSession {
    var preview = ShadowSession()
    preview.observe(snapshot, at: snapshot.sampledAt)
    let ready = snapshot.windows.filter(\.eligible)
    try expect(ready.count >= 2 && !snapshot.completeMembership, "need partial inventory with two usable windows")
    preview.send(.slot(slot), at: snapshot.sampledAt)
    for row in ready.prefix(2) { preview.send(.toggle(row.id), at: snapshot.sampledAt) }
    preview.send(.split(.right), at: snapshot.sampledAt)
    try expect(preview.scene.phase == .proposed && preview.scene.rows.count == 2, "split withheld · \(preview.scene.reason)")
    return preview
}

private func examples(trace: Bool) throws {
    let source = InventoryFixture.desktop().inventory
    let ids = source.windows.map(\.id)
    let first = PointRect(6, 44, 747, 888)
    let second = PointRect(759, 44, 747, 888)
    for count in 1...2 {
        let s = InventoryFixture.desktop(displays: count).inventory
        for slot in 1...20 {
            let demo = try checked(s, slot: slot)
            let external = count == 2 && slot > 10
            let expected = external ? [PointRect(-1594, 40, 791, 954), PointRect(-797, 40, 791, 954)] : [first, second]
            try expect(demo.scene.rows.compactMap(\.proposed) == expected && demo.scene.rows.allSatisfy(\.changed),
                       "point origin, scale, inset or bank \(slot)")
            try expect(demo.scene.display == s.displays[external ? 1 : 0].id, "wrong destination")
        }
    }
    var draft = try checked(source)
    let pair = draft.scene
    try expect(pair.tree == "H 1/2 (W1, W2)", "unexpected BSP")
    try expect(pair.rows.map(\.current) == source.windows.prefix(2).compactMap(\.frame), "rewrote observations")
    if trace {
        print("SYNTHETIC · slot 9 · \(pair.tree) · unmanaged \(source.windows.count - pair.rows.count)")
        for row in pair.rows {
            print("W\(row.id.generation)  \(row.current) → \(row.proposed!)")
        }
    }
    draft.send(.move(.left), at: now)
    try expect(draft.scene.phase == .withheld && draft.scene.reason.contains("boundary") && draft.scene.rows == pair.rows,
               "boundary changed draft")
    if trace { print("WITHHELD · \(draft.scene.reason) · unchanged \(draft.scene.tree)") }
    let ambiguous = source.windows.first { $0.match == .ambiguous }!
    draft.send(.toggle(ambiguous.id), at: now)
    try expect(draft.scene.phase == .withheld && draft.scene.selected == pair.selected, "ambiguous join")
    var replacing = draft
    let last = source.windows.first { $0.match == .metadataOnly }!.id
    replacing.send(.toggle(ids[2]), at: now)
    replacing.send(.toggle(last), at: now)
    replacing.send(.toggle(ids[0]), at: now)
    replacing.send(.toggle(ids[1]), at: now)
    replacing.send(.split(.down), at: now)
    try expect(replacing.scene.phase == .proposed && replacing.scene.selected == [ids[2], last]
               && replacing.scene.tree == "V 1/2 (W3, W5)", "retired draft required a nonexistent anchor")
    var joined = draft
    joined.send(.resize(5), at: now)
    joined.send(.toggle(ids[2]), at: now)
    joined.send(.select(ids[2]), at: now)
    let preceding = joined.scene
    joined.send(.split(.down), at: now)
    try expect(joined.scene.phase == .withheld && joined.scene.tree == preceding.tree
               && joined.scene.rows == preceding.rows, "late anchor silently replaced existing ratios")
    joined.send(.select(ids[0]), at: now)
    joined.send(.split(.down), at: now)
    try expect(joined.scene.phase == .proposed && joined.scene.rows[1] == preceding.rows[1],
               "late split on existing anchor changed a sibling")
    draft.send(.toggle(ids[2]), at: now)
    draft.send(.split(.down), at: now)
    try expect(draft.scene.tree == "H 1/2 (V 1/2 (W1, W3), W2)" && draft.scene.rows[1] == pair.rows[1],
               "late local join disturbed unrelated leaf")
    let three = draft.scene
    draft.send(.solo, at: now)
    try expect(draft.scene.rows.map(\.masked) == [false, true, true], "solo overlap")
    let solo = draft.scene.rows
    draft.send(.split(.left), at: now)
    try expect(draft.scene.phase == .withheld && draft.scene.rows == solo, "split silently discarded solo")
    draft.send(.solo, at: now)
    try expect(draft.scene.rows == three.rows, "restoration")
    draft.send(.select(ids[2]), at: now)
    draft.send(.float, at: now)
    try expect(draft.scene.rows[2].floating && draft.scene.snapshot == source, "float touched observed snapshot")
    let floating = draft.scene.rows
    draft.send(.split(.up), at: now)
    try expect(draft.scene.phase == .withheld && draft.scene.rows == floating, "split silently discarded floating state")
    draft.send(.float, at: now)
    try expect(draft.scene.rows == three.rows, "floating restoration")
    draft.send(.toggle(ids[2]), at: now)
    try expect(draft.scene.rows == pair.rows && draft.scene.anchor == ids[0], "edited membership")
    draft.send(.resize(10), at: now)
    try expect(draft.scene.rows.allSatisfy(\.changed) && draft.scene.rows[0].proposed?.width == 896, "edge rounding")
    draft.send(.move(.right), at: now)
    try expect(draft.scene.rows[0].proposed?.x == 908, "local move")
    draft.send(.clear, at: now)
    try expect(draft.scene.rows.isEmpty && draft.scene.snapshot == source, "draft leaked")
    draft.send(.split(.right), at: now)
    try expect(draft.scene.phase == .withheld && draft.scene.rows.isEmpty, "inferred membership")
    let metadata = source.windows.first { $0.match == .metadataOnly }!
    draft.send(.toggle(metadata.id), at: now)
    draft.send(.toggle(ids[0]), at: now)
    draft.send(.split(.left), at: now)
    try expect(draft.scene.rows[1].proposed == first && draft.scene.snapshot?.completeMembership == false,
               "permission-aware metadata-only proposal")
}

private func changeTests() throws {
    var sweep = Sweep()
    var plan = ShadowSession()
    try sweep.publish(&plan)
    plan = try checked(sweep.reducer.snapshot)
    let prior = plan.scene
    let original = sweep.reducer.snapshot
    sweep.data.server.reverse()
    sweep.data.access.reverse()
    try sweep.publish(&plan)
    try expect(plan.scene.rows == prior.rows && plan.scene.phase == .proposed, "permutation or same sweep invalidated")
    // An unselected external removal must never enter the hypothetical set.
    sweep.data.server.removeAll { $0.number == 25 }
    try sweep.publish(&plan)
    try expect(plan.scene.rows == prior.rows && plan.scene.phase == .proposed, "unmanaged change affected draft")
    for change in 0...7 {
        var test = plan
        var input = sweep
        let shifted = PointRect(50, 100, 750, 600)
        switch change {
        case 0:
            input.data.server.removeAll { $0.number == 21 }
            input.data.access.removeAll { $0.token == 1 }
        case 1:
            input.data.server.removeAll { $0.number == 21 }
            input.data.access.removeAll { $0.token == 1 }
            input.data.server.append(ServerWindow(number: 21, pid: 100, frame: shifted, onScreen: true))
            input.data.access.append(AccessWindow(token: 1, pid: 100, frame: shifted))
        case 2:
            input.data.applications[0] = ObservedApplication(
                process: ProcessIdentity(pid: 100, birth: 900), name: "Reused", access: .observed)
        case 3: input.data.displays.removeLast()
        case 4:
            let prior = input.data.displays[1]
            input.data.displays[1] = DisplayEvidence(
                attachment: prior.attachment, number: 93, frame: prior.frame, usable: prior.usable,
                builtIn: false, main: false, scale: 1, notch: 0)
        case 5: input.reducer.gap(.sleeping)
        case 6: input.data.access.append(AccessWindow(token: 900, pid: 100, frame: prior.rows[0].current))
        default:
            let prior = input.data.displays[0]
            input.data.displays[0] = DisplayEvidence(
                attachment: 9090, number: prior.number, frame: prior.frame, usable: prior.usable,
                builtIn: true, main: true, scale: 2, notch: 180)
        }
        try input.publish(&test)
        try expect(test.scene.phase == .invalidated && test.scene.rows.isEmpty && test.scene.selected.isEmpty,
                   "stale proposal survived \(change)")
        if change == 3 {
            input.data.displays = sweep.data.displays
            try input.publish(&test)
            try expect(test.scene.snapshot?.displays.last?.id != original.displays.last?.id, "revived attachment")
        }
        if change == 2 || change == 5 {
            test.send(.toggle(prior.selected.first!), at: input.time)
            try expect(test.scene.phase == .withheld, "old identity selected")
        }
    }
    let cutoff = sweep.reducer.snapshot.sampledAt + sweep.reducer.snapshot.ttl
    plan.send(.solo, at: cutoff)
    try expect(plan.scene.phase == .invalidated && plan.scene.rows.isEmpty, "deadline equality")
    plan.observe(original, at: now)
    try expect(plan.scene.snapshot?.quality == .stale, "old sample revived expired selection")
}

@main
enum Checks {
    static func main() {
        do {
            let arguments = Array(CommandLine.arguments.dropFirst())
            if arguments == ["benchmark"] { try benchmark(); return }
            guard arguments == [] || arguments == ["trace"] else { throw Failure(message: "usage: [trace|benchmark]") }
            try examples(trace: !arguments.isEmpty)
            try changeTests()
            print("PASS · 40 bank bindings, explicit sets, neighbors, float, solo, TTL, lifetime and display fences")
        } catch {
            FileHandle.standardError.write(Data("FAIL · \(error)\n".utf8))
            exit(1)
        }
    }
}
