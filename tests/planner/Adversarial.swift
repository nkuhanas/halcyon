import DesktopCore
import WindowPlanner

func checkAdversarial() throws {
    let p = screen()
    let s = screen(2, builtIn: false, main: false, model: "S")
    let w = win(1), x = win(2), y = win(3)
    let seed = WorkspaceTree(space: Space(nine, .owner), root: 1,
        nodes: [1: .branch(.horizontal, .half, 2, 3), 2: .leaf(w), 3: .leaf(x)], history: [x.id, w.id])
    var state = try LayoutState(session: session, epoch: 1, policy: .init(), panels: [p, s],
        seeds: [seed, blank(agent, .allocated, win(9))], remembered: [.external: fourteen], selected: nine)
    let edit = LayoutEdit.insert(win(10), nine, Placement(direction: .right, pointer: .init(10, 5, on: p.id, at: 1)))
    var cut = observe(state, for: edit)
    cut.history = [win(10).id]
    cut.focused = win(10).id
    try require(try proposal(state, edit, cut: cut).next.trees[nine]?.leaves == [w, x, win(10)],
                "new leaf cannot erase predecessor")
    cut.arrivals.append(Arrival(win(11, generation: 10), in: nine))
    try rejects(.refused(.ambiguousTarget)) { _ = try proposal(state, edit, cut: cut) }
    for pid in [w.process, win(10).process] {
        let conflict = ManagedWindow(id: win(11).id, alias: 11, process: pid, birth: 2)
        var pending = observe(state, for: edit)
        pending.arrivals.append(Arrival(conflict, in: nine))
        try rejects(.refused(.staleIdentity)) { _ = try proposal(state, edit, cut: pending) }
        pending.arrivals.reverse()
        try rejects(.refused(.staleIdentity)) { _ = try proposal(state, edit, cut: pending) }
    }
    let reused = ManagedWindow(id: win(10).id, alias: 10, process: w.process, birth: w.birth + 1)
    try rejects(.refused(.staleIdentity)) { _ = try proposal(state, .insert(reused, nine, .init())) }
    try rejects(.refused(.staleIdentity)) {
        _ = try LayoutState(session: session, epoch: 1, policy: .init(), panels: [p],
                            seeds: [seed, blank(fourteen, .owner, reused)])
    }
    var closed = state
    try advance(&closed, .remove(w, nine))
    try advance(&closed, .insert(reused, nine, .init()))

    try advance(&state, .allocate(agent, s.id))
    let promoted = screen(2, builtIn: false, main: true, model: "S")
    for arrangement in [[promoted], [screen(main: false), promoted]] {
        let plan = try proposal(state, .screens(arrangement))
        try require(plan.next.allocations.isEmpty && plan.next.placed(win(9), in: agent)?.display == nil
                    && plan.notes.contains(.displaySuspended), "agent followed promotion to main")
        try require(plan.next.visible.values.contains(nine), "owner visibility lost")
    }
    let renamed = screen(2, number: 41, builtIn: false, main: false, model: "S")
    let renumbered = try proposal(state, .screens([p, renamed]))
    try require(renumbered.changes.contains { $0.before?.displayNumber == 2 && $0.after?.displayNumber == 41 },
                "renumbered alias missing from changed frames")

    let wide = win(1, min: .init(400, 1)), deep = win(3, min: .init(400, 1)), bystander = win(4)
    let manual = WorkspaceTree(
        space: Space(nine, .owner), root: 1,
        nodes: [1: .branch(.horizontal, Fraction(1, 10), 2, 3),
                2: .branch(.horizontal, .half, 4, 5), 3: .leaf(bystander),
                4: .leaf(wide), 5: .branch(.vertical, .half, 6, 7), 6: .leaf(x), 7: .leaf(deep)])
    let clamped = try LayoutState(session: session, epoch: 1, policy: .init(), panels: [p], seeds: [manual])
    let swap = try proposal(clamped, .move(wide, nine, .right))
    let original = clamped.trees[nine]!
    let moved = swap.next.trees[nine]!
    try require(original.selected == wide.id && moved.selected == wide.id && moved.history.isEmpty,
                "default selection followed the vacated position")
    try require(swap.changes.count == 2 && moved.bounds[bystander.id] == original.bounds[bystander.id]
                && moved.bounds[y.id] == original.bounds[y.id] && moved.bounds[x.id] == original.bounds[wide.id],
                "relaxed minimum shifted unrelated frames")

    var restored = swap.next
    try advance(&restored, .toggleFloat(bystander, nine))
    try advance(&restored, .toggleFloat(bystander, nine))
    try require(restored.trees[nine]?.bounds == moved.bounds, "float round trip forgot resolved split")
    let shift = screen(rect: .init(1, -10, 1600, 1000))
    try advance(&restored, .screens([shift]))
    for (id, old) in moved.bounds {
        try require(restored.trees[nine]?.bounds[id] == PixelRect(old.x + 1, old.y - 10, old.width, old.height),
                    "translation changed a cut")
    }
    try checkFloatReflow()

    var implicit = try LayoutState(session: session, epoch: 1, policy: .init(), panels: [p],
                                   seeds: [blank(nine, .owner, w)], selected: nine)
    try advance(&implicit, .insert(x, nine, .init(direction: .left)))
    try require(implicit.trees[nine]?.selected == w.id && implicit.trees[nine]?.history.isEmpty == true,
                "an arrival stole implicit selection")
    try advance(&implicit, .toggleFloat(w, nine))
    try require(implicit.trees[nine]?.selected == w.id, "selection lost on float")
    try advance(&implicit, .remove(w, nine))
    try require(implicit.trees[nine]?.selected == x.id, "retired default selection")
    try advance(&implicit, .toggleFloat(x, nine))
    try rejects(.refused(.invalidTree)) {
        _ = try LayoutState(session: session, epoch: 2, policy: .init(), panels: [p],
                            seeds: [implicit.trees[nine]!])
    }
}
private func checkFloatReflow() throws {
    let laptop = screen()
    let external = screen(2, builtIn: false, main: false, model: "S", scale: 1,
                          rect: .init(-1600, 34, 1600, 966))
    let tight = screen(2, builtIn: false, main: false, model: "S", scale: 1,
                       rect: .init(-400, 34, 400, 966))
    let tile = win(1, min: .init(400, 100))
    var state = try LayoutState(session: session, epoch: 1, policy: .init(inset: 12), panels: [laptop, external],
                                seeds: [blank(fourteen, .owner, tile)], selected: fourteen)
    try advance(&state, .toggleFloat(tile, fourteen))
    let base = state.placed(tile, in: fourteen)?.frame
    try require(base == PixelRect(-1588, 46, 1576, 942), "wrong float baseline")
    var folded = state
    for generation in 3...10 {
        try advance(&folded, .screens([laptop]))
        try require(folded.placed(tile, in: fourteen)?.frame == laptop.usable, "lost scale conversion")
        let reattached = screen(UInt64(generation), number: 2, builtIn: false, main: false, model: "S",
                                scale: 1, rect: external.usable)
        try advance(&folded, .screens([laptop, reattached]))
        try require(folded.placed(tile, in: fourteen)?.frame == base, "clipping persisted after reattach")
    }

    var masked = state
    try advance(&masked, .toggleSolo(tile, fourteen))
    try rejects(.refused(.infeasible)) { _ = try proposal(masked, .screens([laptop, tight])) }
    try advance(&state, .send(tile, from: fourteen, to: nine, .init()))
    try advance(&state, .screens([laptop, tight]))
    try rejects(.refused(.staleAnchor)) {
        _ = try proposal(state, .send(tile, from: nine, to: fourteen, .init(anchor: win(9).id, required: true)))
    }
    let sent = try advance(&state, .send(tile, from: nine, to: fourteen, .init(anchor: win(9).id)))
    try require(sent.notes.contains(.staleHint), "float forgot missing optional anchor")
    try require(state.placed(tile, in: fourteen)?.frame?.width == 400, "unmasked float below minimum")
    try rejects(.refused(.infeasible)) { _ = try proposal(state, .toggleSolo(tile, fourteen)) }
    try advance(&state, .toggleFullscreen(tile, fourteen))
    try require(state.placed(tile, in: fourteen)?.frame == tight.usable, "fullscreen underestimated room")
}
