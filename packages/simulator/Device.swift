import DesktopCore

// An independent, addressable platform image. Only this type writes its rows.
// The synthetic workspace tag is observable here. Native applications would
// require a separate ledger for workspace membership.
struct SimDevice: Sendable {
    private(set) var displays: [SimDisplay] = []
    private var rows: [UInt64: SimWindow] = [:]
    private(set) var writes: UInt64 = 0

    init(_ validated: SimScene) {
        replaceFromOutside(validated)
    }

    mutating func replaceFromOutside(_ validated: SimScene) {
        displays = validated.displays
        rows = Dictionary(uniqueKeysWithValues: validated.windows.map { ($0.id.window, $0) })
    }

    var readback: SimScene {
        SimScene(displays: displays, windows: Array(rows.values))
    }

    // Do not accept acknowledgement alone. Read back every unchanged or edited
    // row outside separately quarantined scopes, including additions and deaths.
    func matches(_ expected: SimScene, excluding spaces: Set<SpaceID> = []) -> Bool {
        guard displays == expected.displays else { return false }
        var count = 0
        for window in expected.windows where !spaces.contains(window.space) {
            guard rows[window.id.window] == window else { return false }
            count += 1
        }
        if spaces.isEmpty { return count == rows.count }
        for window in rows.values where !spaces.contains(window.space) {
            count -= 1
        }
        return count == 0
    }

    func canIssue(_ edits: [SimEdit]) -> Bool {
        edits.allSatisfy { rows[$0.alias] == $0.before }
    }

    func canHoldPrefix(_ edits: [SimEdit], count: Int) -> Bool {
        var size = rows.count
        for edit in edits.prefix(count) {
            if edit.before == nil { size += 1 }
            if edit.after == nil { size -= 1 }
        }
        return size <= SimScene.windowLimit
    }

    // A single, bounded, synchronous handoff under the simulator's writer
    // fence. A prefix fault can strand a move after the first affected leaf.
    mutating func apply(_ edits: [SimEdit], displays next: [SimDisplay], count: Int) {
        if next != displays {
            displays = next
            writes += 1
        }
        for edit in edits.prefix(count) {
            rows[edit.alias] = edit.after
            writes += 1
        }
    }

    mutating func resizeOnly(_ edits: [SimEdit]) {
        for edit in edits {
            guard let row = rows[edit.alias], let old = row.frame, let new = edit.after?.frame else {
                continue
            }
            let resized = SimFrame(x: old.x, y: old.y, width: new.width, height: new.height)
            guard resized.valid else { continue }
            rows[edit.alias] = SimWindow(
                id: row.id, space: row.space, display: row.display, frame: resized, mode: row.mode,
                visibility: row.visibility)
            writes += 1
        }
    }

    // Compensate only reversible placements with exact pre/post evidence. An
    // intervening user move, birth change or real closure requires adoption.
    func canRestore(_ edits: [SimEdit]) -> Bool {
        for edit in edits where rows[edit.alias] != edit.before {
            guard let before = edit.before, let after = edit.after,
                before.id == after.id, rows[edit.alias] == after
            else { return false }
        }
        return true
    }

    mutating func restore(_ edits: [SimEdit]) {
        for edit in edits where rows[edit.alias] != edit.before {
            rows[edit.alias] = edit.before
            writes += 1
        }
    }
}
