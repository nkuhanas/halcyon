import DesktopCore
import WindowPlanner

/// A moved window leaves its place and splits the tile it moves toward.
func checkMoves() throws {
    let panel = screen(rect: PixelRect(0, 0, 2560, 1400))
    let big = win(1), low = win(2), top = win(3), upper = win(4), lower = win(5)
    func start(_ root: Int, _ nodes: [Int: Node]) throws -> LayoutState {
        try LayoutState(session: session, epoch: 1, policy: .init(gap: 0, inset: 0), panels: [panel],
                        seeds: [WorkspaceTree(space: Space(nine, .owner), root: root, nodes: nodes)], selected: nine)
    }
    func frames(_ state: LayoutState, _ expected: [(ManagedWindow, [Int])], _ label: String) throws {
        let tree = state.trees[nine]!
        for (w, frame) in expected { try require(tree.bounds[w.id]?.ints == frame, "\(label): \(w.alias) \(tree.bounds[w.id]?.ints ?? [])") }
        try require(tree.leaves.count == expected.count, "\(label): membership")
    }
    // A big window on the right, and a spiral that runs to the top left.
    let spiral = try start(1, [
        1: .branch(.horizontal, .half, 2, 3), 3: .leaf(big),
        2: .branch(.vertical, .half, 4, 5), 5: .leaf(low),
        4: .branch(.horizontal, .half, 6, 7), 7: .leaf(top),
        6: .branch(.vertical, .half, 8, 9), 8: .leaf(upper), 9: .leaf(lower)])
    var state = spiral
    let plan = try advance(&state, .move(low, nine, .right))
    let left = [(top, [640, 0, 640, 1400]), (upper, [0, 0, 640, 700]), (lower, [0, 700, 640, 700])]
    try frames(state, left + [(big, [1280, 0, 1280, 700]), (low, [1280, 700, 1280, 700])], "right joins the big window, below")
    try require(plan.changes.count == 5, "every changed window is reported")
    try advance(&state, .move(low, nine, .up))
    try frames(state, left + [(low, [1280, 0, 1280, 700]), (big, [1280, 700, 1280, 700])], "then up is the top right")
    try rejects(.refused(.boundary)) { _ = try proposal(state, .move(low, nine, .up)) }

    state = spiral
    try advance(&state, .move(top, nine, .right))
    try frames(state, [(upper, [0, 0, 1280, 350]), (lower, [0, 350, 1280, 350]), (low, [0, 700, 1280, 700]),
                       (top, [1280, 0, 1280, 700]), (big, [1280, 700, 1280, 700])], "level with where it was")

    // Into a wide tile from outside: the near half, then past it.
    state = try start(1, [1: .branch(.vertical, .half, 2, 3), 3: .leaf(low),
                          2: .branch(.horizontal, Fraction(1, 5), 4, 5), 5: .leaf(big),
                          4: .branch(.vertical, .half, 6, 7), 6: .leaf(top), 7: .leaf(upper)])
    try advance(&state, .move(top, nine, .right))
    try frames(state, [(upper, [0, 0, 512, 700]), (top, [512, 0, 1024, 700]), (big, [1536, 0, 1024, 700]), (low, [0, 700, 2560, 700])],
               "the near half")
    try advance(&state, .move(top, nine, .right))
    try frames(state, [(upper, [0, 0, 512, 700]), (big, [512, 0, 1024, 700]), (top, [1536, 0, 1024, 700]), (low, [0, 700, 2560, 700])],
               "then past it")

    // The other side of the split closes over the old place, so the window lands beyond the tile.
    state = try start(1, [1: .branch(.horizontal, Fraction(1, 5), 2, 3), 2: .leaf(big),
                          3: .branch(.vertical, .half, 4, 5), 4: .leaf(top), 5: .leaf(low)])
    try advance(&state, .move(big, nine, .right))
    let tree = state.trees[nine]!
    try require(tree.bounds[big.id]!.x == 1280, "a move never stays on its own side")

    // Two halves of one split trade places and keep the ratio.
    state = try start(1, [1: .branch(.horizontal, Fraction(1, 4), 2, 3), 2: .leaf(big), 3: .leaf(low)])
    try advance(&state, .move(big, nine, .right))
    try frames(state, [(low, [0, 0, 640, 1400]), (big, [640, 0, 1920, 1400])], "one split")

    // With nothing on that side, a pair turns: the window gets the half it moves toward.
    state = try start(1, [1: .branch(.vertical, Fraction(1, 4), 2, 3), 2: .leaf(big), 3: .leaf(low)])
    try advance(&state, .move(low, nine, .right))
    try frames(state, [(big, [0, 0, 1280, 1400]), (low, [1280, 0, 1280, 1400])], "a stacked pair turns")
    try rejects(.refused(.boundary)) { _ = try proposal(state, .move(low, nine, .right)) }
    try advance(&state, .move(low, nine, .up))
    try frames(state, [(low, [0, 0, 2560, 700]), (big, [0, 700, 2560, 700])], "and back")
    // Only the pair turns, and a whole group can be the other half.
    state = spiral
    try advance(&state, .move(upper, nine, .left))
    try frames(state, [(upper, [0, 0, 320, 700]), (lower, [320, 0, 320, 700]), (top, [640, 0, 640, 700]),
                       (low, [0, 700, 1280, 700]), (big, [1280, 0, 1280, 1400])], "the rest stays")
    state = spiral
    try advance(&state, .move(low, nine, .left))
    try frames(state, [(low, [0, 0, 640, 1400]), (upper, [640, 0, 320, 700]), (lower, [640, 700, 320, 700]),
                       (top, [960, 0, 320, 1400]), (big, [1280, 0, 1280, 1400])], "beside a group")
    // Windows too wide to stand side by side stay as they are.
    let broad = win(7, min: .init(2000, 100))
    state = try start(1, [1: .branch(.vertical, .half, 2, 3), 2: .leaf(broad), 3: .leaf(low)])
    try advance(&state, .move(low, nine, .right))
    try frames(state, [(broad, [0, 0, 2000, 1400]), (low, [2000, 0, 560, 1400])], "a wide window keeps its minimum")
    let vast = win(8, min: .init(2560, 100))
    state = try start(1, [1: .branch(.vertical, .half, 2, 3), 2: .leaf(vast), 3: .leaf(low)])
    try rejects(.refused(.infeasible)) { _ = try proposal(state, .move(low, nine, .right)) }

    // A tile too small to split trades places.
    let wide = win(6, min: .init(100, 1400))
    state = try start(1, [1: .branch(.horizontal, .half, 2, 3), 3: .leaf(big),
                          2: .branch(.horizontal, .half, 4, 5), 4: .leaf(low), 5: .leaf(wide)])
    try advance(&state, .move(wide, nine, .right))
    try frames(state, [(low, [0, 0, 640, 1400]), (big, [640, 0, 640, 1400]), (wide, [1280, 0, 1280, 1400])], "too small to split")
}
