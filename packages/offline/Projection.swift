import DesktopCore
import Delegation
import WindowPlanner

extension DesktopSession {
    package var scene: DesktopScene {
        let displays = state.panels.values.sorted { $0.number < $1.number }.compactMap { display($0) }
        let status = platform
        let slots = (1...20).map { number -> SceneSlot in
            let slot = Fixture.slot(number)
            let stale = status.uncertainSpaces.contains(slot)
            let known = status.status.quality == .verified || status.status.quality == .partial
            let quality: Freshness = !known ? .unknown : (stale ? .stale : .current)
            return SceneSlot(
                number: number, focused: slot == state.selected, visible: state.visible.values.contains(slot),
                occupancy: known ? state.trees[slot]?.members.count : nil, freshness: quality)
        }
        let latest = events.first
        return DesktopScene(
            displays: displays, slots: slots, metrics: providers.values,
            outputGeneration: providers.outputGeneration, lease: allocationView(),
            actions: Registry.descriptors, chords: Registry.chords,
            events: events, scenario: scenario, tick: tick, length: Self.duration, paused: paused,
            selectedSlot: Fixture.number(state.selected) ?? 1, selectedWindow: selectedWindow?.id.generation,
            inputs: inputs, hud: latest?.tick == tick ? latest?.title : nil, task: task.summary)
    }

    private func allocationView() -> SceneLease {
        let totals = broker.totals
        let summary: String
        if cleanupPending { summary = "Grant fenced · cleanup pending" }
        else if let start = leaseBaseline {
            let good = totals.verified - start.verified
            let unknown = totals.unknown - start.unknown
            let cancelled = totals.cancelled - start.cancelled
            summary = "\(good) verified · \(unknown) unknown · \(cancelled) cancelled"
        } else { summary = "Ready for a scoped workspace" }
        return SceneLease(
            active: activeLease, suspended: suspended, cleanupPending: cleanupPending,
            generation: lease?.generation ?? 0,
            expires: Int(lease?.expires ?? 0), widget: lease.flatMap { broker.widget($0) }, summary: summary,
            outstanding: totals.unresolved, quarantined: broker.quarantined)
    }

    private func display(_ panel: Panel) -> SceneDisplay? {
        guard let home = state.visible[panel.id], let tree = state.trees[home] else { return nil }
        let agent = home == Fixture.agent
        let uncertain = platform.uncertainSpaces.contains(home) ? readback.windows : []
        var windows: [SceneWindow] = []
        if !agent || activeLease {
            for w in tree.leaves + tree.floating {
                guard let row = state.placed(w, in: home), row.visible, let frame = row.frame,
                    let data = content[w.id.generation] else { continue }
                let rect = SceneRect(
                    x: frame.x - panel.usable.x, y: frame.y - panel.usable.y + 34 * panel.scale,
                    width: frame.width, height: frame.height)
                var divergent: SceneRect?
                if let actual = uncertain.first(where: {
                    $0.id == w.simulated && $0.display == panel.simulated && $0.space == home && $0.visibility == .visible
                })?.frame {
                    let observed = SceneRect(
                        x: actual.x - panel.usable.x, y: actual.y - panel.usable.y + 34 * panel.scale,
                        width: actual.width, height: actual.height)
                    if observed != rect { divergent = observed }
                }
                windows.append(SceneWindow(
                    id: w.id.generation, app: data.kind, title: data.title, detail: data.detail, frame: rect,
                    selected: tree.selected == w.id && (agent || state.selected == home),
                    floating: row.floating, fullscreen: tree.mask == .fullscreen(w.id),
                    solo: tree.mask == .solo(w.id), tab: data.kind == .yazi ? yazi.tabs[SimulatedYazi.target] : nil,
                    divergentFrame: divergent, inputs: data.inputs))
            }
        }
        return SceneDisplay(
            number: panel.number, generation: panel.id.generation, name: panel.model, workspace: home.rawValue,
            width: panel.usable.width, height: panel.usable.height + 34 * panel.scale, scale: panel.scale,
            notch: panel.builtIn ? 180 : 0, agent: agent, slot: Fixture.number(home), windows: windows,
            tree: agent && !activeLease ? "Grant fenced · cleanup pending" : tree.descriptionForInspector)
    }
}

extension WorkspaceTree {
    // A flat traversal also handles deliberately skewed test trees.
    var descriptionForInspector: String {
        enum Token { case visit(Int), text(String) }
        var stack = root.map { [Token.visit($0)] } ?? []
        var label = root == nil ? "Empty" : ""
        while let token = stack.popLast() {
            switch token {
            case .text(let value): label += value
            case .visit(let key):
                switch nodes[key] {
                case .leaf(let w): label += "#\(w.id.generation)"
                case .branch(let axis, let share, let low, let high):
                    label += "\(axis == .horizontal ? "H" : "V") \(share.numerator)/\(share.denominator) ("
                    stack.append(contentsOf: [.text(")"), .visit(high), .text(", "), .visit(low)])
                case nil: return "Incomplete tree"
                }
            }
        }
        for w in floating { label += "  float #\(w.id.generation)" }
        return label
    }
}
