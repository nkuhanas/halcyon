import DesktopCore
import WindowInventory
import WindowPlanner

// Lifetime mapping is deliberately one-way. Shadow windows use sequential
// local IDs in an independent universe. A draft cannot be fed back as a
// membership seed or an executable plan for the observed machine.
struct Draft: Sendable {
    let destination: ObservedDisplay
    private let top: Int
    private let home: SpaceID
    private var state: LayoutState
    private var members: [WindowID: ManagedWindow] = [:]
    private var serial: UInt64 = 0

    static func panel(_ displays: [ObservedDisplay], slot: Int) throws(PlanError) -> ObservedDisplay {
        guard (1...20).contains(slot) else { throw .refused(.scope) }
        let primary = displays.first(where: \.builtIn) ?? displays.first(where: \.main)
        guard let primary else { throw .needsEvidence(.displayLoss) }
        let others = displays.filter { $0.id != primary.id }
        guard slot <= 10 || others.count <= 1 else { throw .needsEvidence(.displayBinding) }
        return slot <= 10 ? primary : others.first ?? primary
    }

    init(displays: [ObservedDisplay], slot: Int) throws(PlanError) {
        let display = try Self.panel(displays, slot: slot)
        self.destination = display
        let usable = display.usable
        guard usable.valid, display.frame.valid, (1...8).contains(display.scale) else {
            throw .refused(.geometry)
        }
        top = max(usable.y, display.frame.y + 34)
        let height = usable.y + usable.height - top
        guard height > 0 else { throw .refused(.infeasible) }
        let scale = display.scale
        let session = SessionID("temporary.draft")
        let local = Panel(id: DisplayID(session: session, epoch: 1, generation: 1), number: 1,
                          model: "Draft", builtIn: display.builtIn, main: true, scale: scale,
                          usable: PixelRect(0, 0, usable.width * scale, height * scale))
        home = SpaceID("owner.\(slot)")
        // Only this explicit workspace is in the draft universe. Other
        // displays, real Spaces and unselected windows are never populated.
        state = try LayoutState(session: session, epoch: 1, policy: LayoutPolicy(gap: 6 * scale, inset: 6 * scale),
                                panels: [local], selected: home)
    }

    var tree: String { state.trees[home]?.descriptionForInspector { "W\($0.alias)" } ?? "" }
    var isEmpty: Bool { members.isEmpty }
    var hasSolo: Bool { state.trees[home]?.mask != nil }
    var hasFloating: Bool { state.trees[home]?.floating.isEmpty == false }
    func includes(_ id: WindowID) -> Bool { members[id] != nil }

    func project(_ row: ObservedWindow, current: PointRect) -> ShadowRow? {
        guard let member = members[row.id], let placed = state.placed(member, in: home), let frame = placed.frame
        else { return nil }
        // Project edges, not sizes, so a fractional point split cannot add
        // a seam. Restore the target display's *point* origin after scaling.
        let s = destination.scale
        let proposal = PointRect(
            destination.usable.x + frame.x / s, top + frame.y / s,
            (frame.x + frame.width) / s - frame.x / s, (frame.y + frame.height) / s - frame.y / s)
        return ShadowRow(id: row.id, current: current, proposed: proposal,
                         changed: current != proposal || !placed.visible,
                         floating: placed.floating, masked: !placed.visible)
    }

    mutating func insert(_ row: ObservedWindow, nextTo anchor: WindowID?, side: Side) throws(PlanError) {
        guard !includes(row.id), row.eligible, row.app.pid > 0, serial < .max else { throw .refused(.staleIdentity) }
        let scale = destination.scale
        let next = ManagedWindow(
            id: WindowID(session: state.version.session, epoch: 1, generation: serial + 1),
            alias: row.id.generation, process: UInt64(row.app.pid), birth: row.app.birth,
            minimum: Minimum(96 * scale, 60 * scale))
        let placement = Placement(direction: side, anchor: anchor.flatMap { members[$0]?.id }, required: !members.isEmpty)
        try edit(.insert(next, home, placement), arrivals: [Arrival(next, in: home)])
        members[row.id] = next
        serial += 1
    }

    mutating func change(_ action: ShadowAction, anchor: WindowID) throws(PlanError) {
        guard let w = members[anchor] else { throw .refused(.staleAnchor) }
        switch action {
        case .toggle:
            try edit(.remove(w, home))
            members[anchor] = nil
        case .move(let side): try edit(.move(w, home, side))
        case .solo: try edit(.toggleSolo(w, home))
        case .float: try edit(.toggleFloat(w, home))
        case .resize(let delta):
            guard (-95...95).contains(delta), delta != 0 else { throw .refused(.infeasible) }
            guard let p = state.trees[home]?.parentShare(of: w.id) else { throw .refused(.boundary) }
            let percent = p.share.numerator * 100 / p.share.denominator + (p.low ? delta : -delta)
            guard (5...95).contains(percent) else { throw .refused(.infeasible) }
            try edit(.resize(w, home, Fraction(percent, 100)))
        default: throw .refused(.scope)
        }
    }

    private mutating func edit(_ edit: LayoutEdit, arrivals: [Arrival] = []) throws(PlanError) {
        guard let tree = state.trees[home], state.version.source.sequence < .max else { throw .refused(.capacity) }
        let base = state.version
        // Verified here refers solely to the entire in-memory *hypothesis*.
        // InventorySnapshot.completeMembership remains false at every step.
        let evidence = TreeEvidence(version: tree.version, members: tree.members,
                                    membership: .verified, geometry: .verified)
        let cut = LayoutObservation(
            base: base, stamp: Stamp(epoch: 1, sequence: base.source.sequence + 1), tick: base.revision,
            topology: .verified, visible: Set(state.visible.map { VisibleSlot($0.key, $0.value) }),
            inventory: .trees([home: evidence]), arrivals: arrivals)
        let intent = LayoutIntent(cause: base.revision, expected: base, edit: edit)
        let planned = try LayoutPlanner.plan(prior: state, observation: cut, intent: intent, policy: state.policy).get()
        state = try planned.applying(to: state, observation: cut, policy: state.policy)
    }
}
