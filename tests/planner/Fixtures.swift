import DesktopCore
import Foundation
import WindowPlanner

struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

func require(
    _ test: @autoclosure () throws -> Bool, _ message: String,
    file: StaticString = #fileID, line: UInt = #line
) throws {
    guard try test() else { throw Failure("\(file):\(line) \(message)") }
}

func rejects(_ expected: PlanError, _ action: () throws -> Void) throws {
    do { try action() }
    catch let error as PlanError {
        try require(error == expected, "got \(error), expected \(expected)")
        return
    }
    throw Failure("unexpected success, expected \(expected)")
}

let session = SessionID("fixture")
let nine = SpaceID("owner.9")
let fourteen = SpaceID("owner.14")
let agent = SpaceID("agent.Q")
let park = SpaceID("internal.park")
let stash = SpaceID("internal.solo.9")

func win(
    _ n: UInt64, birth: UInt64 = 1, generation: UInt64? = nil, min: Minimum = Minimum(1, 1)
) -> ManagedWindow {
    ManagedWindow(
        id: WindowID(session: session, epoch: 1, generation: generation ?? n),
        alias: n, process: n, birth: birth, minimum: min)
}

func screen(
    _ generation: UInt64 = 1, number: UInt64? = nil, builtIn: Bool = true, main: Bool = true,
    model: String = "laptop", scale: Int = 2, rect: PixelRect = PixelRect(0, 0, 1600, 1000)
) -> Panel {
    Panel(
        id: DisplayID(session: session, epoch: 1, generation: generation), number: number ?? generation,
        model: model, builtIn: builtIn, main: main, scale: scale, usable: rect)
}

func blank(
    _ id: SpaceID = nine, _ kind: SpaceKind = .owner, _ w: ManagedWindow? = nil
) -> WorkspaceTree {
    WorkspaceTree(space: Space(id, kind), root: w == nil ? nil : 1, nodes: w.map { [1: .leaf($0)] } ?? [:])
}

func observe(_ state: LayoutState, for edit: LayoutEdit, tick: Tick? = nil) -> LayoutObservation {
    var trees: [SpaceID: TreeEvidence] = [:]
    for (id, tree) in state.trees {
        trees[id] = TreeEvidence(
            version: tree.version, members: tree.members, membership: .verified, geometry: .verified)
    }
    var pending: [Arrival] = []
    if case .insert(let w, let id, _) = edit { pending.append(Arrival(w, in: id)) }
    let v = state.version
    return LayoutObservation(
        base: v, stamp: .init(epoch: v.source.epoch, sequence: v.source.sequence + 1),
        tick: tick ?? v.tick + 1, topology: .verified,
        visible: Set(state.visible.map { VisibleSlot($0.key, $0.value) }),
        inventory: .trees(trees), arrivals: pending)
}

func proposal(
    _ state: LayoutState, _ edit: LayoutEdit, cut: LayoutObservation? = nil
) throws -> LayoutPlan {
    try LayoutPlanner.plan(
        prior: state, observation: cut ?? observe(state, for: edit),
        intent: .init(cause: state.version.revision, expected: state.version, edit: edit), policy: state.policy
    ).get()
}

// Rebuild the entire inventory, including unrelated and suspended trees,
// instead of trusting affected-space hints or the planner's local edit set.
private func fullPlacement(_ state: LayoutState) throws -> [WindowID: PlacedWindow] {
    var rows: [WindowID: PlacedWindow] = [:]
    for (home, tree) in state.trees {
        for w in tree.leaves + tree.floating {
            guard let row = state.placed(w, in: home), rows.updateValue(row, forKey: w.id) == nil else {
                throw Failure("duplicate or missing member in complete scene")
            }
        }
    }
    return rows
}

private func checkDelta(_ prior: LayoutState, _ plan: LayoutPlan) throws {
    let a = try fullPlacement(prior), b = try fullPlacement(plan.next)
    let delta = Set(a.keys).union(b.keys).filter { a[$0] != b[$0] }.sorted { $0.generation < $1.generation }
    try require(delta.count == plan.changes.count, "wrong change count for \(plan.intent.edit)")
    for (key, item) in zip(delta, plan.changes) {
        try require(item.before == a[key] && item.after == b[key], "wrong change for \(key)")
    }
}

@discardableResult
func advance(_ state: inout LayoutState, _ edit: LayoutEdit) throws -> LayoutPlan {
    let cut = observe(state, for: edit)
    let plan = try proposal(state, edit, cut: cut)
    try checkDelta(state, plan)
    state = try plan.applying(to: state, observation: cut, policy: state.policy)
    return plan
}

struct Seed: RandomNumberGenerator {
    var value: UInt64
    mutating func next() -> UInt64 {
        value = value &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return value
    }
}

// Permutations affect storage and enumeration only, never event or tree order.
struct Storage {
    let seed: UInt64
    func order<T>(_ values: [T]) -> [T] {
        guard seed != 0 else { return values }
        var generator = Seed(value: seed)
        return values.shuffled(using: &generator)
    }
    func bankSeeds(except skip: [SpaceID]) -> [WorkspaceTree] {
        LayoutPolicy.ownerBanks.flatMap(\.slots).filter { !skip.contains($0) }.map { blank($0) }
    }
}

extension PixelRect {
    var ints: [Int] { [x, y, width, height] }
}

func outline(_ tree: WorkspaceTree) throws -> String {
    guard let root = tree.root else { return "∅" }
    enum Token { case node(Int), literal(String) }
    var stack = [Token.node(root)]
    var text = ""
    while let item = stack.popLast() {
        switch item {
        case .literal(let s): text += s
        case .node(let id):
            switch tree.nodes[id] {
            case .leaf(let w): text += String(w.alias)
            case .branch(let axis, let ratio, let lo, let hi):
                text += "\(axis == .horizontal ? "H" : "V")\(ratio.numerator)/\(ratio.denominator)("
                stack.append(contentsOf: [.literal(")"), .node(hi), .literal(", "), .node(lo)])
            case nil: throw Failure("broken child")
            }
        }
    }
    return text
}

func describe(_ tree: WorkspaceTree) throws -> String {
    let frames = tree.leaves.map { "\($0.alias)=\(tree.bounds[$0.id]?.ints.description ?? "suspended")" }
    return try outline(tree) + "  " + frames.joined(separator: "  ")
}
