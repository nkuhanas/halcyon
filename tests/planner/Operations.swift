import DesktopCore
import WindowPlanner

func checkLocalEdits() throws {
    let a = win(1), b = win(2), c = win(3), d = win(4)
    let panel = screen(rect: .init(-601, -50, 1003, 705))
    let policy = LayoutPolicy(gap: 3, inset: 1)
    var state = try LayoutState(session: session, epoch: 1, policy: policy, panels: [panel], selected: nine)
    try advance(&state, .insert(a, nine, .init()))
    try advance(&state, .insert(b, nine, .init(direction: .right)))
    try require(state.trees[nine]?.bounds[a.id] == PixelRect(-600, -49, 499, 703), "floor split")
    try advance(&state, .resize(a, nine, Fraction(3, 5)))
    let resized = state.trees[nine]!
    try require(resized.bounds[b.id] == PixelRect(1, -49, 400, 703), "rational remainder")
    try advance(&state, .insert(c, nine, .init(direction: .down, anchor: b.id, required: true)))
    let three = state.trees[nine]!
    try require(three.bounds[a.id] == resized.bounds[a.id], "unrelated manual split moved")
    try require(three.parentShare(of: a.id)?.share == Fraction(3, 5), "lost manual ratio")
    var nested = state
    let patch = try advance(&nested, .resize(a, nine, Fraction(1, 3)))
    let subtree = nested.trees[nine]!
    try require(subtree.bounds[a.id] == PixelRect(-600, -49, 332, 703)
                && subtree.bounds[b.id] == PixelRect(-265, -49, 666, 350)
                && subtree.bounds[c.id] == PixelRect(-265, 304, 666, 350), "nested subtree partition")
    try require(patch.changes.count == 3 && subtree.leaves == three.leaves, "incomplete nested delta")
    let local = try advance(&nested, .resize(b, nine, Fraction(3, 5)))
    try require(local.changes.count == 2 && nested.trees[nine]?.bounds[a.id] == subtree.bounds[a.id],
                "unrelated ancestor moved")
    try advance(&state, .focus(a, nine, .right))
    try require(state.trees[nine]?.selected == b.id, "directional tie")
    try rejects(.refused(.boundary)) { _ = try proposal(state, .focus(a, nine, .left)) }
    try advance(&state, .move(b, nine, .down))
    try require(state.trees[nine]?.leaves == [a, c, b] && state.trees[nine]?.selected == b.id, "local swap")
    try advance(&state, .move(b, nine, .up))
    try advance(&state, .toggleFloat(b, nine))
    try require(state.trees[nine]?.floating == [b] && state.trees[nine]?.leaves == [a, c], "float partition")
    let hintedFloat = try proposal(state, .insert(d, nine, .init(anchor: b.id)))
    try require(hintedFloat.notes.contains(.staleHint), "float selected by hint")
    try advance(&state, .toggleFloat(b, nine))
    try require(try outline(state.trees[nine]!) == outline(three) && state.trees[nine]?.bounds == three.bounds,
                "float restoration")
    try advance(&state, .toggleFloat(b, nine))
    try advance(&state, .remove(c, nine))
    let anchored = try advance(&state, .toggleFloat(b, nine))
    try require(anchored.notes.contains(.reanchored), "stale float anchor did not replan")
    let oldNavigation = state.version.navigation
    let transfer = try advance(&state, .send(b, from: nine, to: fourteen, .init()))
    try require(state.selected == nine && state.version.navigation == oldNavigation, "followed a send")
    try require(state.trees[nine]?.leaves == [a] && state.trees[fourteen]?.leaves == [b], "non-atomic send")
    let linked = transfer.changes.filter { $0.before?.window == b && $0.after?.window == b }
    try require(linked.count == 1 && linked[0].after?.visible == false, "missing transfer delta")
    try advance(&state, .toggleFullscreen(a, nine))
    try require(state.placed(a, in: nine)?.frame == panel.usable, "fullscreen excluded usable margin")
    try rejects(.refused(.masked)) { _ = try proposal(state, .toggleSolo(a, nine)) }
    try advance(&state, .toggleFullscreen(a, nine))
    try advance(&state, .toggleFloat(a, nine))
    let second = screen(2, builtIn: false, main: false, model: "Second", scale: 1,
                        rect: PixelRect(1500, -100, 1200, 900))
    try advance(&state, .screens([panel, second]))
    try advance(&state, .send(a, from: nine, to: fourteen, .init()))
    try require(state.trees[fourteen]?.bounds[a.id] == PixelRect(1500, -100, 500, 351), "float scale conversion")
}

func checkMinima() throws {
    let a = win(1, min: .init(400, 100)), b = win(2, min: .init(250, 101))
    let panel = screen(rect: .init(-2, 5, 703, 300))
    var state = try LayoutState(
        session: session, epoch: 1, policy: .init(gap: 3), panels: [panel], seeds: [blank(nine, .owner, a)])
    let split = try advance(&state, .insert(b, nine, .init(direction: .right)))
    try require(split.notes.contains(.minimumClamped) && state.trees[nine]?.bounds[a.id]?.width == 400, "clamp")
    let before = state
    try rejects(.refused(.infeasible)) {
        try advance(&state, .insert(win(3, min: .init(50, 100)), nine, .init(direction: .right, anchor: a.id)))
    }
    try require(state == before, "failed split changed tree")
    try rejects(.refused(.infeasible)) {
        try advance(&state, .screens([screen(rect: .init(0, 0, 652, 300))]))
    }
    try require(state == before, "infeasible topology partially applied")
    try rejects(.refused(.infeasible)) { _ = try proposal(state, .resize(b, nine, Fraction(Int.max, 1))) }
}

func checkOverlays(storage: Storage, report: inout Report) throws {
    let left = screen(), right = screen(2, builtIn: false, main: false, model: "External")
    let a = win(1), b = win(2, generation: 3), c = win(3, generation: 2), d = win(4)
    var state = try LayoutState(
        session: session, epoch: 1, policy: LayoutPolicy(), panels: storage.order([left, right]),
        seeds: storage.order([blank(nine, .owner, a), blank(fourteen, .owner, c), blank(agent, .allocated)]),
        remembered: [.external: fourteen], selected: nine)
    try advance(&state, .insert(b, nine, .init(direction: .right)))
    try advance(&state, .resize(a, nine, Fraction(3, 5)))
    let original = state.trees[nine]!
    try advance(&state, .toggleSolo(a, nine))
    try require(state.placed(b, in: nine)?.visible == false && state.placed(c, in: fourteen)?.visible == true,
                "solo escaped its home")
    try advance(&state, .toggleSolo(a, nine))
    let restored = state.trees[nine]!
    try require(restored.nodes == original.nodes && restored.history == original.history
                && restored.bounds == original.bounds && restored.mask == nil, "non-reversible solo")
    try advance(&state, .toggleSolo(a, nine))
    let delayed = LayoutEdit.insert(d, nine, Placement(direction: .down, anchor: b.id, required: true))
    let superseded = try proposal(state, delayed)
    try advance(&state, .navigate(nine))
    try rejects(.refused(.stalePlan)) {
        _ = try superseded.applying(to: state, observation: observe(state, for: delayed), policy: state.policy)
    }
    try advance(&state, .navigate(fourteen))
    let placement = try advance(&state, delayed)
    try require(placement.changes.allSatisfy { $0.after?.visible == false } && state.selected == fourteen,
                "late arrival acquired attention")
    try require(try outline(state.trees[nine]!) == "H3/5(1, V1/2(2, 4))", "hidden insertion")
    try rejects(.refused(.staleIdentity)) { _ = try proposal(state, delayed) }
    var variant = state
    try advance(&variant, .toggleFloat(d, nine))
    try advance(&variant, .send(b, from: nine, to: fourteen, .init()))
    try advance(&variant, .remove(a, nine))
    try require(variant.trees[nine]?.mask == nil && variant.trees[nine]?.floating == [d]
                && variant.trees[fourteen]?.members == [b, c], "sent sibling resurrected")
    try advance(&state, .remove(b, nine))
    try require(try outline(state.trees[nine]!) == "H3/5(1, 4)", "prune")
    let otherIntent = LayoutEdit.remove(c, fourteen)
    let stranded = try proposal(state, otherIntent)
    try advance(&state, .screens([left]))
    try rejects(.refused(.stalePlan)) {
        _ = try stranded.applying(to: state, observation: observe(state, for: otherIntent), policy: state.policy)
    }
    try advance(&state, .remove(a, nine))
    try require(state.trees[nine]?.leaves == [d] && state.trees[nine]?.mask == nil
                && state.trees[fourteen]?.leaves == [c], "target closure")
    try rejects(.refused(.scope)) { _ = try proposal(state, .send(d, from: nine, to: agent, .init())) }
    report.canonical.append(try "solo \(describe(state.trees[nine]!)) \(describe(state.trees[fourteen]!))")
}
