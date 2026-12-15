import DesktopCore
import WindowPlanner

private func assertPartition(_ tree: WorkspaceTree, canvas: PixelRect, gap: Int) throws {
    guard let root = tree.root else {
        try require(tree.leaves.isEmpty && tree.nodes.isEmpty, "orphaned nodes")
        return
    }
    var seen = Set<Int>()
    var leaves: [ManagedWindow] = []
    var stack: [(Int, PixelRect)] = [(root, canvas)]
    while let (k, frame) = stack.popLast() {
        try require(seen.insert(k).inserted && frame.width > 0 && frame.height > 0, "cycle or negative frame")
        switch tree.nodes[k] {
        case .leaf(let w):
            try require(tree.bounds[w.id] == frame && !tree.isFloating(w.id), "mismatched leaf geometry")
            leaves.append(w)
        case .branch(let axis, _, let a, let b):
            // Derive the dividing line from actual leaf extents. Check the
            // partition without calling the planner's fraction implementation.
            var edge = b
            while case .branch(_, _, let first, _) = tree.nodes[edge] { edge = first }
            guard case .leaf(let tile) = tree.nodes[edge], let r = tree.bounds[tile.id] else {
                throw Failure("missing high subtree")
            }
            let low: PixelRect, high: PixelRect
            if axis == .horizontal {
                low = .init(frame.x, frame.y, r.x - frame.x - gap, frame.height)
                high = .init(r.x, frame.y, frame.x + frame.width - r.x, frame.height)
            } else {
                low = .init(frame.x, frame.y, frame.width, r.y - frame.y - gap)
                high = .init(frame.x, r.y, frame.width, frame.y + frame.height - r.y)
            }
            stack.append((b, high))
            stack.append((a, low))
        case nil: throw Failure("missing child")
        }
    }
    try require(tree.leaves == leaves && tree.nodes.count == seen.count, "lost or reordered nodes")
}

func propertyChecks(storage: Storage, report: inout Report) throws {
    let panel = screen(rect: PixelRect(-300, -220, 8192, 8192))
    for seed: UInt64 in [7, 89, 4097, 9953] {
        var rng = Seed(value: seed)
        var state = try LayoutState(
            session: session, epoch: 1, policy: LayoutPolicy(gap: 2), panels: [panel],
            seeds: storage.order(storage.bankSeeds(except: [])))
        var homes: [UInt64: SpaceID] = [:]
        var fresh: UInt64 = 1
        for _ in 0..<256 {
            let ids = homes.keys.sorted()
            let choice = Int(rng.next() >> 32) % 8
            let w = ids.isEmpty ? 0 : ids[Int(rng.next() >> 32) % ids.count]
            let space = homes[w] ?? nine
            let dest = space == nine ? fourteen : nine
            let direction = Side.allCases[Int(rng.next() >> 32) % Side.allCases.count]
            let before = state
            do {
                if homes.isEmpty || (homes.count < 48 && choice < 3) {
                    try advance(&state, .insert(win(fresh), space, .init(direction: direction)))
                    homes[fresh] = space
                    fresh += 1
                } else if choice == 3 || homes.count == 48 {
                    try advance(&state, .remove(win(w), space))
                    homes[w] = nil
                } else if choice == 4 {
                    try advance(&state, .send(win(w), from: space, to: dest, .init(direction: direction)))
                    homes[w] = dest
                } else if choice == 5 {
                    try advance(&state, .toggleFloat(win(w), space))
                } else if choice == 6 {
                    try advance(&state, .move(win(w), space, direction))
                } else {
                    try advance(&state, .resize(win(w), space, Fraction(3, 5)))
                }
            } catch PlanError.refused(let r) where r == .infeasible || r == .boundary {
                try require(state == before, "partial edit")
            }
            for id in [nine, fourteen] {
                let tree = state.trees[id]!
                try assertPartition(tree, canvas: panel.usable, gap: 2)
                let expected = homes.filter { $0.value == id }.keys.sorted()
                try require((tree.leaves + tree.floating).map(\.alias).sorted() == expected
                            && tree.members.map(\.alias).sorted() == expected, "membership diverged at \(seed)")
            }
            try require(state.trees[SpaceID("owner.1")]?.version == 1, "unrelated version churn")
        }
        report.canonical.append(try "seed \(seed) \(describe(state.trees[nine]!)) \(describe(state.trees[fourteen]!))")
    }

    // A 1,000-branch comb with 1,001 leaves. Subtree minima force clamping
    // instead of a chain of zero-width tiles, without recursive operations.
    var rows: [(Int, Node)] = [(1001, .leaf(win(1001)))]
    for n in 1...1000 {
        rows.append((n, .branch(.horizontal, .half, 1001 + n, n + 1)))
        rows.append((1001 + n, .leaf(win(UInt64(n)))))
    }
    let deep = WorkspaceTree(space: Space(nine, .owner), root: 1, nodes: Dictionary(uniqueKeysWithValues: storage.order(rows)))
    var state = try LayoutState(session: session, epoch: 1, policy: .init(gap: 1), panels: [panel], seeds: [deep])
    try assertPartition(state.trees[nine]!, canvas: panel.usable, gap: 1)
    try advance(&state, .remove(win(1000), nine))
    try assertPartition(state.trees[nine]!, canvas: panel.usable, gap: 1)
    try require(state.trees[nine]?.leaves.count == 1000, "deep prune")
}
