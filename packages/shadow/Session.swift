import DesktopCore
import WindowInventory
import WindowPlanner

// Sole owner of the disposable ledger. This type exposes only a render model.
// No commands, real handles, closures, actuator or clock leave this boundary.
package struct ShadowSession: Sendable {
    private var snapshot: InventorySnapshot?
    private var observed: [WindowID: ObservedWindow] = [:]
    private var selected: [WindowID] = []
    private var slot = 9
    private var anchor: WindowID?
    private var draft: Draft?
    private var now: Tick = 0
    package private(set) var scene = ShadowScene(
        snapshot: nil, slot: 9, selected: [], anchor: nil, rows: [], phase: .empty,
        reason: "Choose a source to inspect windows.", tree: "", display: nil)

    package init() {}

    package mutating func observe(_ incoming: InventorySnapshot, at time: Tick) {
        now = max(now, time)
        let next = incoming.aged(at: now)
        let prior = snapshot
        if let prior, prior.session == next.session {
            // A late callback must not restore expired evidence. Re-check the
            // deadline even when the callback carries an older source cut.
            if next.stamp.epoch < prior.stamp.epoch || (next.stamp.epoch == prior.stamp.epoch
                && (next.stamp.sequence < prior.stamp.sequence || next.revision < prior.revision
                    || (prior.stamp == next.stamp && !prior.coherent && next.coherent))) {
                _ = current()
                return
            }
        }
        snapshot = next
        var rows: [WindowID: ObservedWindow] = [:]
        for row in next.windows {
            guard rows.updateValue(row, forKey: row.id) == nil else {
                observed.removeAll()
                snapshot = nil
                invalidate("Duplicate window identity. Refresh the inventory.")
                return
            }
        }
        let previous = observed
        observed = rows
        guard current() else { return }
        if let prior, !selected.isEmpty {
            guard prior.session == next.session, prior.stamp.epoch == next.stamp.epoch,
                  prior.isCurrent(at: now), prior.topology == next.topology, prior.displays == next.displays
            else {
                invalidate("Display, source or freshness changed. Choose the set again.")
                return
            }
            for id in selected {
                guard let before = previous[id], let after = rows[id], after.eligible,
                      before.app == after.app, before.number == after.number,
                      before.display == after.display, before.frame == after.frame,
                      before.match == after.match, before.role == after.role
                else {
                    invalidate("W\(id.generation) changed or disappeared. Choose the set again.")
                    return
                }
            }
        }
        // Do not discard an explanation on a provider-only refresh.
        if scene.phase == .invalidated || scene.phase == .withheld {
            publish(scene.phase, scene.reason)
        } else { present() }
    }

    package mutating func send(_ action: ShadowAction, at time: Tick) {
        now = max(now, time)
        if action == .clear { reset() }
        guard current(), let snapshot else { return }
        do {
            switch action {
            case .clear: break
            case .slot(let value):
                guard (1...20).contains(value) else { throw PlanError.refused(.scope) }
                if value != slot { draft = nil }
                slot = value
            case .toggle(let id):
                guard let row = observed[id], row.eligible, id.session == snapshot.session,
                      id.epoch == snapshot.stamp.epoch else {
                    let issue = observed[id]?.issues.first?.displayName ?? "unknown lifetime"
                    publish(.withheld, "W\(id.generation) · \(issue). Select a current, unambiguous window.")
                    return
                }
                if let index = selected.firstIndex(of: id) {
                    if var next = draft, next.includes(id) {
                        try next.change(action, anchor: id)
                        // Pending arrivals do not keep a vacated tree alive.
                        // The next split seeds the remaining checked set.
                        draft = next.isEmpty ? nil : next
                    }
                    selected.remove(at: index)
                    if anchor == id {
                        anchor = selected.first { draft?.includes($0) == true } ?? selected.first
                    }
                    if selected.isEmpty { draft = nil }
                } else {
                    guard selected.count < 8 else {
                        publish(.withheld, "Limit of 8 windows. Uncheck a row before adding another.")
                        return
                    }
                    selected.append(id)
                    if anchor == nil { anchor = id }
                }
            case .select(let id):
                guard selected.contains(id) else { throw PlanError.refused(.staleAnchor) }
                anchor = id
            case .split(let side):
                guard let anchor, selected.count >= 2 else {
                    publish(.withheld, "Select at least two eligible windows to split.")
                    return
                }
                var proposal: Draft
                if let draft, selected.contains(where: { !draft.includes($0) }) {
                    // A late arrival has no pre-insertion bounds. Refuse an
                    // unanchored join rather than reconstructing existing splits.
                    guard draft.includes(anchor) else { throw PlanError.refused(.staleAnchor) }
                    proposal = draft
                } else {
                    guard draft?.hasSolo != true else { throw PlanError.refused(.masked) }
                    guard draft?.hasFloating != true else {
                        publish(.withheld, "Return floating members to tiles before rebuilding the split.")
                        return
                    }
                    proposal = try Draft(displays: snapshot.displays, slot: slot)
                }
                // New members must join the exact selected leaf. If one
                // insertion fails, no partial tree becomes visible.
                for id in [anchor] + selected.filter({ $0 != anchor }) where !proposal.includes(id) {
                    guard let row = observed[id] else { throw PlanError.refused(.staleIdentity) }
                    try proposal.insert(row, nextTo: id == anchor ? nil : anchor, side: side)
                }
                draft = proposal
            case .move, .resize, .solo, .float:
                guard let anchor, var proposed = draft, selected.allSatisfy(proposed.includes) else {
                    publish(.withheld, "Split the checked set before editing the layout.")
                    return
                }
                try proposed.change(action, anchor: anchor)
                draft = proposed
            }
            present()
        } catch let error as PlanError {
            let reason = switch error {
            case .needsEvidence(let why), .refused(let why): why
            }
            let advice = switch reason {
            case .staleAnchor: "Select a tiled member of the current draft."
            case .boundary: "No neighbor or split in this direction."
            case .masked: "Exit solo before editing another tile."
            case .infeasible: "Too little room. Try fewer windows or a different direction."
            case .displayBinding: "More than one external destination. Use the first bank."
            case .scope: "Select an owner slot from 1 to 20."
            default: "Check current identities and the proposed destination."
            }
            publish(.withheld, "\(reason.rawValue) · \(advice)")
        } catch {
            publish(.withheld, "Missing layout evidence. Refresh and check the selected set.")
        }
    }

    private mutating func current() -> Bool {
        guard let snapshot else {
            publish(.empty, "Waiting for an inventory.")
            return false
        }
        guard snapshot.isCurrent(at: now) else {
            let aged = snapshot.aged(at: now)
            self.snapshot = aged
            let issue = aged.issues.last?.displayName ?? "incomplete"
            invalidate("\(issue) · Refresh and select current windows.")
            return false
        }
        return true
    }

    private mutating func reset() {
        selected.removeAll()
        draft = nil
        anchor = nil
    }

    private mutating func invalidate(_ message: String) {
        reset()
        publish(.invalidated, message)
    }

    private mutating func present() {
        if let draft, selected.allSatisfy(draft.includes) {
            publish(.proposed, "Hypothetical slot \(slot) · checked windows only. No workspace or effect verified.")
        } else if draft != nil {
            publish(.choosing, "Select an existing tile as the anchor, then split to add the new windows.")
        } else {
            publish(.choosing, "Check two or more windows, then choose a split. All other windows stay unmanaged.")
        }
    }

    private mutating func publish(_ phase: ShadowPhase, _ why: String) {
        let rows = selected.compactMap { id -> ShadowRow? in
            guard let row = observed[id], let current = row.frame else { return nil }
            return draft?.project(row, current: current)
                ?? ShadowRow(id: id, current: current, proposed: nil, changed: false, floating: false, masked: false)
        }
        let display = draft?.destination.id ?? snapshot.flatMap { try? Draft.panel($0.displays, slot: slot).id }
        scene = ShadowScene(snapshot: snapshot, slot: slot, selected: selected, anchor: anchor, rows: rows,
                            phase: phase, reason: why, tree: draft?.tree ?? "", display: display)
    }
}
