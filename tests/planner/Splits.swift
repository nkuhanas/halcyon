import DesktopCore
import Foundation
import WindowPlanner

struct Golden: Codable, Equatable {
    let name, side: String
    let order: [UInt64]
    let rects: [[Int]]
    let focus: Int
}

struct SplitFixtures: Decodable {
    struct Input: Decodable {
        let name: String
        let anchorBounds, pointer: [Int]
        let recent: [UInt64]
        let hint: UInt64?
        let eligible: Bool
    }
    let schema, gap: Int
    let space: SpaceID
    let arrival: UInt64
    let cases: [Input]

    func check(_ expected: [Golden], storage: Storage, report: inout Report) throws {
        try require(schema == 1 && cases.count == 12 && expected.count == 12, "P0 corpus")
        for (sample, golden) in zip(cases, expected) {
            // P0's fixed third window, remembered anchor and reconstructed
            // bounds belong to the fixture. No shell/vendor logic in the planner.
            let frame = sample.anchorBounds
            try require(frame.count == 4 && frame.prefix(2) == [0, 0] && sample.pointer.count == 2, "bounds")
            let left = sample.recent.isEmpty ? 0 : 600
            let panel = screen(rect: PixelRect(-left, 0, left + frame[2], frame[3]))
            let anchor = win(20), other = win(10), newcomer = win(arrival)
            let entries: [(Int, Node)] = left == 0 ? [(1, .leaf(anchor))] : [
                (1, .branch(.horizontal, Fraction(1, frame[2] == 600 ? 2 : 3), 2, 3)),
                (2, .leaf(other)), (3, .leaf(anchor)),
            ]
            let tree = WorkspaceTree(
                space: Space(space, .owner), root: 1, nodes: Dictionary(uniqueKeysWithValues: storage.order(entries)),
                history: [anchor.id])
            let state = try LayoutState(
                session: session, epoch: 1, policy: LayoutPolicy(gap: gap), panels: [panel],
                seeds: storage.order(storage.bankSeeds(except: [space]) + [tree]), selected: space)
            guard let before = state.trees[space] else { throw Failure("missing seed") }
            try require(before.bounds[anchor.id]?.ints == frame, "incorrect pre-insertion frame")
            let pointer = PointerSample(sample.pointer[0], sample.pointer[1], on: panel.id, at: 1)
            let p = Placement(anchor: sample.hint.map { win($0).id }, pointer: pointer)
            let edit = LayoutEdit.insert(newcomer, space, p)
            var cut = observe(state, for: edit)
            cut.focused = anchor.id
            cut.history = sample.recent.map { win($0).id }
            cut.arrivals = [Arrival(newcomer, in: space, eligible: sample.eligible)]
            var next = state
            var reason: String
            var edits: [WindowEdit] = []
            var notes: [PlanNote] = []
            do {
                let plan = try proposal(state, edit, cut: cut)
                next = try plan.applying(to: state, observation: cut, policy: state.policy)
                edits = plan.changes
                notes = plan.notes
                reason = plan.side?.rawValue ?? "missing"
                try require(sample.eligible && edits.count == 2, "nonlocal placement")
                try require(edits.compactMap { $0.after?.window.alias } == [20, 30], "unordered edits")
                try require(next.trees[space]?.version == before.version + 1, "tree version")
            } catch PlanError.refused(.joinDenied) {
                reason = PlanReason.joinDenied.rawValue
                try require(!sample.eligible && next == state && edits.isEmpty, "changed after refusal")
            }
            guard let after = next.trees[space] else { throw Failure("missing result") }
            try require(after.history == before.history && state.visible == next.visible, "attention change")
            let result = Golden(
                name: sample.name, side: reason, order: after.leaves.map(\.alias),
                rects: after.leaves.compactMap { after.bounds[$0.id]?.ints },
                focus: Int(next.version.navigation - state.version.navigation))
            try require(result == golden, "P0 mismatch \(result)")
            report.splits.append(result)
            report.canonical.append(
                try "\(sample.name) \(outline(after)) \(next.version.revision) \(edits.count) \(notes.map(\.rawValue))")
            if sample.name == "prior-focus" || sample.name == "failed-join" {
                report.trace.append(try """
                    \(sample.name)  \(reason)  changes=\(edits.count)  attention=\(result.focus)
                      before  \(describe(before))
                      after   \(describe(after))
                    """)
            }
        }
    }
}

func checkInsertion() throws {
    let panel = screen(rect: PixelRect(-600, 0, 1200, 960))
    let a = win(10), b = win(20), c = win(30)
    let seed = WorkspaceTree(
        space: Space(nine, .owner), root: 1,
        nodes: [1: .branch(.horizontal, .half, 2, 3), 2: .leaf(a), 3: .leaf(b)])
    let state = try LayoutState(session: session, epoch: 1, policy: .init(), panels: [panel], seeds: [seed])
    let pointer = PointerSample(450, 200, on: panel.id, at: 1)
    func insert(
        _ hint: WindowID?, _ recent: [WindowID], _ required: Bool = false,
        point: PointerSample? = nil, focus: WindowID? = nil, direction: Side? = nil
    ) throws -> LayoutPlan {
        let p = Placement(direction: direction, anchor: hint, required: required, pointer: point ?? pointer)
        let edit = LayoutEdit.insert(c, nine, p)
        var cut = observe(state, for: edit, tick: 2)
        cut.history = recent
        cut.focused = focus
        return try proposal(state, edit, cut: cut)
    }
    let expected = try insert(nil, [b.id, a.id])
    for candidate in [
        try insert(nil, [c.id, b.id]), try insert(b.id, [c.id, b.id]), try insert(win(999).id, [c.id, b.id]),
        try insert(win(20, generation: 100).id, [b.id]), try insert(nil, [], focus: b.id), try insert(nil, []),
    ] {
        try require(candidate.next == expected.next && candidate.changes == expected.changes && candidate.side == .up,
                    "equivalent anchor changed authoritative geometry")
    }
    try rejects(.refused(.staleAnchor)) { _ = try insert(win(999).id, [b.id], true) }
    let oldPointer = PointerSample(450, 200, on: screen(99).id, at: 1)
    try require(try insert(b.id, [], point: oldPointer).notes == [.noPointer], "retired pointer")
    // b is 600 by 960. Without a pointer the longer side splits.
    try require(try insert(b.id, [], point: oldPointer).side == .down, "a tall tile splits top and bottom")
    try require(try insert(b.id, [], direction: .left).side == .left, "explicit override")
    let distant = PointerSample(0, -100, on: panel.id, at: 1)
    let tie = try insert(nil, [], point: distant)
    try require(tie.changes.first?.before?.window == a, "equal distance must use tree order")
    let edge = PointerSample(0, 480, on: panel.id, at: 1)
    let edgePlan = try insert(nil, [], point: edge)
    try require(edgePlan.side == .down && edgePlan.changes.first?.before?.window == b, "shared edge")
}
