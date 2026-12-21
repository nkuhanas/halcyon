import DesktopCore
import WindowPlanner

package struct OwnerIntent: Sendable {
    package let command: Command
    package let target: ManagedWindow?
    package let pointer: PointerSample?
    package init(_ command: Command, target: ManagedWindow? = nil, pointer: PointerSample? = nil) {
        self.command = command
        self.target = target
        self.pointer = pointer
    }
}

package enum DesktopEdit: Sendable {
    case acquire
    case owner(OwnerIntent)
    case noticed(ManagedWindow)
    case arrived(ManagedWindow, Int, Placement, floating: Bool, share: Fraction? = nil)
    // Publish one final layout when several hosts exit between two cuts.
    case departed(Set<ManagedWindow>)
    package static func gone(_ window: ManagedWindow) -> Self { .departed([window]) }
}

package struct FrameSample: Sendable {
    package let sequence, tick: UInt64
    package let frames: [ManagedWindow: Rect]
    package init(sequence: UInt64, tick: UInt64, frames: [ManagedWindow: Rect]) {
        self.sequence = sequence
        self.tick = tick
        self.frames = frames
    }
}

package struct PlacementRequest: Equatable, Sendable {
    package let window: ManagedWindow
    package let expected, desired: Rect
    package let visible: Bool
    package func verified(_ frame: Rect, screens: [Screen]) -> Bool {
        guard frame.valid else { return false }
        if visible { return desired.matches(frame) || Screen.clippedAtEdge(frame, target: desired, on: screens) }
        return abs(frame.width - desired.width) <= 1 && abs(frame.height - desired.height) <= 1
            && Screen.confirmsPark(frame, target: desired, on: screens)
    }
}

package struct PendingLayout: Sendable {
    fileprivate let base: LayoutState
    fileprivate let priorSequence: UInt64
    fileprivate let input: FrameSample
    fileprivate let proposed: OwnerDesk
    fileprivate let tiles: [ManagedWindow: Rect]
    package let placements: [PlacementRequest]
    package let attention: ManagedWindow?
    package var writes: [PlacementRequest] {
        placements.filter { !$0.verified($0.expected, screens: proposed.screens) }
    }
}

// One owner. A request consumes a new platform observation. Only a distinct
// subsequent one can commit it. There is no retry of an uncertain effect.
package struct OwnerDesk: Sendable {
    package static let limit = 96
    package internal(set) var layout: LayoutState
    package let screens: [Screen]
    package internal(set) var floatFrames: [ManagedWindow: Rect] = [:]
    private var kept: [ManagedWindow: (tile: Rect, frame: Rect)] = [:]
    package private(set) var lastSequence: UInt64 = 0
    private var lastTick: UInt64 = 0

    init(layout: LayoutState, screens: [Screen]) {
        self.layout = layout
        self.screens = screens
    }

    package var selected: Int { Slot.number(layout.selected)! }
    package var visible: [Int] { layout.visible.values.compactMap(Slot.number).sorted() }
    package var members: Set<ManagedWindow> {
        var result = Set<ManagedWindow>()
        layout.forEachPlacement { place, _ in result.insert(place.window) }
        return result
    }
    package func home(_ w: ManagedWindow) -> SpaceID? {
        layout.trees.first(where: { $0.value.window(w.id) == w })?.key
    }
    package var selection: ManagedWindow? {
        guard let tree = layout.trees[layout.selected], let id = tree.selected else { return nil }
        return tree.window(id)
    }
    package func exposed(_ w: ManagedWindow) -> Bool {
        home(w).flatMap { layout.placed(w, in: $0) }?.visible == true
    }

    mutating func advance(_ edit: LayoutEdit, tick: UInt64) throws {
        let v = layout.version
        var evidence: [SpaceID: TreeEvidence] = [:]
        for id in edit.affected(in: layout) {
            guard let tree = layout.trees[id] else { throw WMFailure.incomplete }
            evidence[id] = TreeEvidence(version: tree.version, members: tree.members,
                                        membership: .verified, geometry: .verified)
        }
        var arrivals: [Arrival] = []
        if case .insert(let w, let slot, _) = edit { arrivals = [Arrival(w, in: slot)] }
        let observation = LayoutObservation(
            base: v, stamp: Stamp(epoch: v.source.epoch, sequence: v.source.sequence + 1), tick: tick,
            topology: .verified, visible: Set(layout.visible.map { VisibleSlot($0.key, $0.value) }),
            inventory: .trees(evidence), arrivals: arrivals)
        let intent = LayoutIntent(cause: v.revision, expected: v, edit: edit)
        let plan = try LayoutPlanner.plan(prior: layout, observation: observation, intent: intent,
                                          policy: layout.policy).get()
        layout = try plan.applying(to: layout, observation: observation, policy: layout.policy)
    }

    // Rejoin a late application without replaying an edit, re-seeding other
    // trees or granting attention. Its frames are observations, not proof
    // that the new split has been placed. Only a later layout can do that.
    package mutating func reattach(_ saved: Resident, _ first: FrameSample, _ second: FrameSample) throws {
        let window = saved.window, slot = Slot.id(saved.slot)
        var expected = members
        guard lastSequence > 0, first.sequence > lastSequence, first.tick >= lastTick,
              second.sequence > first.sequence, second.tick >= first.tick,
              expected.count < Self.limit, expected.insert(window).inserted,
              Set(first.frames.keys) == expected, first.frames == second.frames,
              first.frames.values.allSatisfy(\.valid), saved.frame.valid,
              let destination = layout.panel(for: slot), layout.trees[slot]?.mask == nil
        else { throw WMFailure.noReadback }
        var next = self
        try next.advance(.insert(window, slot, Placement()), tick: second.tick)
        if saved.floating {
            try next.advance(.toggleFloat(window, slot), tick: second.tick)
            next.floatFrames[window] = try next.floatingFrame(saved.frame, for: window, on: destination)
        }
        guard next.layout.selected == layout.selected, next.layout.visible == layout.visible,
              selection == nil || next.selection == selection else { throw WMFailure.focusChanged }
        next.lastSequence = second.sequence
        next.lastTick = second.tick
        self = next
    }

    // Recreate logical homes from a local hint only after two equal,
    // complete live reads. This publishes an observation, never a placement
    // or an attention effect. The next owner intent plans from fresh frames.
    package mutating func rejoin(_ first: FrameSample, _ second: FrameSample,
                                 observedSplit: Int? = nil) throws {
        guard lastSequence == 0, first.sequence > 0, second.sequence > first.sequence,
              second.tick >= first.tick, first.frames == second.frames,
              first.frames.values.allSatisfy(\.valid), Set(first.frames.keys) == members
        else { throw WMFailure.noReadback }
        if let slot = observedSplit {
            // Adopt only a proven visible split. Keep logical attention
            // on the other bank if it was selected before the interruption.
            let prior = layout.selected, shown = Slot.id(slot)
            guard let panel = layout.panel(for: shown), layout.visible[panel.id] != shown,
                  let tree = layout.trees[shown], tree.leaves.count >= 2,
                  tree.members.allSatisfy({ id in
                      second.frames[id].map { !Screen.parked($0, on: screens) } == true
                  }) else { throw WMFailure.incomplete }
            var next = self
            try next.advance(.navigate(shown), tick: second.tick)
            if layout.panel(for: prior)?.id != panel.id {
                try next.advance(.navigate(prior), tick: second.tick)
            }
            self = next
        }
        lastSequence = second.sequence
        lastTick = second.tick
    }

    package func prepare(_ change: DesktopEdit, given input: FrameSample,
                         beforeRedirection: [ManagedWindow: Rect] = [:]) throws -> PendingLayout {
        guard input.sequence > lastSequence, input.tick >= lastTick,
              input.frames.count <= Self.limit, input.frames.values.allSatisfy(\.valid) else {
            throw WMFailure.stale
        }
        var expected = members
        switch change {
        case .arrived(let w, _, _, _, _):
            guard expected.insert(w).inserted else { throw WMFailure.identityChanged }
        case .departed(let lost):
            guard !lost.isEmpty, lost.isSubset(of: expected) else { throw WMFailure.identityChanged }
            expected.subtract(lost)
        default: break
        }
        guard Set(input.frames.keys) == expected else { throw WMFailure.incomplete }
        var next = self
        // A floating window can be moved directly. Remember its most
        // recent visible frame, never its parked or maximized location.
        layout.forEachPlacement { place, _ in
            guard place.visible, place.floating, layout.trees[place.home]?.mask == nil,
                  let frame = beforeRedirection[place.window] ?? input.frames[place.window],
                  !Screen.parked(frame, on: screens),
                  let panel = screens.first(where: { $0.panel.id == place.display }),
                  panel.presents(frame) else { return }
            // A failed or superseded move may have parked the window
            // or left it on another display. Neither is a fresh drag.
            next.floatFrames[place.window] = frame
        }
        var attention: ManagedWindow?
        switch change {
        case .acquire:
            guard lastSequence == 0 else { throw WMFailure.stale }
        case .departed(let lost):
            for w in lost.sorted(by: { $0.alias < $1.alias }) {
                guard let id = home(w) else { throw WMFailure.identityChanged }
                try next.advance(.remove(w, id), tick: input.tick)
                next.floatFrames[w] = nil
                next.kept[w] = nil
            }
        case .arrived(let w, let n, let hint, let floating, let share):
            let slot = Slot.id(n)
            try next.advance(.insert(w, slot, hint), tick: input.tick)
            // A verified resize belongs to this new branch alone. The
            // intermediate 50/50 plan never becomes a committed state.
            if let share {
                guard !floating, hint.required, hint.anchor != nil else { throw WMFailure.refused }
                try next.advance(.resize(w, slot, share), tick: input.tick)
            }
            if floating {
                try next.advance(.toggleFloat(w, slot), tick: input.tick)
                guard let frame = input.frames[w], !Screen.parked(frame, on: screens),
                      let destination = next.layout.panel(for: slot) else { throw WMFailure.drift }
                next.floatFrames[w] = try next.floatingFrame(frame, for: w, on: destination)
            }
        case .noticed(let w):
            guard let slot = home(w), exposed(w) else { throw WMFailure.noTarget }
            try next.advance(.pick(w, slot), tick: input.tick)
        case .owner(let intent):
            attention = try next.perform(intent, input)
        }
        var placements: [PlacementRequest] = []
        var tiles: [ManagedWindow: Rect] = [:]
        try next.layout.forEachPlacement { p, _ in
            guard let from = input.frames[p.window], let panel = screens.first(where: { $0.panel.id == p.display }),
                  let pixels = p.frame else { throw WMFailure.incomplete }
            let desired: Rect
            if case .noticed = change {
                // Observing focus does not authorize a geometry repair.
                // Still require a complete, independently stable census.
                guard p.visible != Screen.parked(from, on: screens) else { throw WMFailure.drift }
                desired = from
            } else if !p.visible {
                if Screen.parked(from, on: screens) {
                    desired = from
                } else if !panel.presents(from),
                          let source = screens.first(where: { $0.presents(from) }),
                          let corner = try? source.park(from, avoiding: screens) {
                    // A cross-display position change can resize even a tiled
                    // window. Hide it on its current display and cross only
                    // when we have the destination's actual visible frame.
                    desired = corner
                } else {
                    desired = try panel.park(from, avoiding: screens)
                }
            } else if p.floating, next.layout.trees[p.home]?.mask == nil,
                      let free = next.floatFrames[p.window] {
                desired = try next.floatingFrame(free, for: p.window, on: panel.panel)
                next.floatFrames[p.window] = desired
            } else {
                let tile = panel.points(pixels)
                tiles[p.window] = tile
                if let own = next.kept[p.window], own.tile == tile,
                   abs(own.frame.width - from.width) <= 1, abs(own.frame.height - from.height) <= 1 {
                    desired = from.offset(x: own.frame.x, y: own.frame.y)
                } else {
                    desired = tile
                }
            }
            guard desired.valid else { throw WMFailure.refused }
            placements.append(PlacementRequest(window: p.window, expected: from, desired: desired, visible: p.visible))
        }
        // Hide outgoing windows first. Stable ordering also makes compensation
        // and fault injection independent of dictionary iteration.
        placements.sort { ($0.visible ? 1 : 0, $0.window.alias) < ($1.visible ? 1 : 0, $1.window.alias) }
        return PendingLayout(base: layout, priorSequence: lastSequence, input: input, proposed: next, tiles: tiles,
                             placements: placements, attention: attention)
    }

    // A profiled float can first appear on the wrong monitor. Keep the
    // native size instead of using the tiling placeholder as its frame.
    func floatingFrame(_ frame: Rect, for window: ManagedWindow, on destination: Panel,
                       from source: Panel? = nil) throws -> Rect {
        guard let target = screens.first(where: { $0.panel.id == destination.id }) else {
            throw WMFailure.display
        }
        if (source == nil || source?.id == destination.id) && target.presents(frame) { return frame }
        let from = source ?? screens.max(by: {
            frame.intersection($0.bounds) < frame.intersection($1.bounds)
        })?.panel
        guard let from else { throw WMFailure.display }
        let pixels = PixelRect(frame.x * from.scale, frame.y * from.scale,
                               frame.width * from.scale, frame.height * from.scale)
        return target.points(try pixels.translated(from: from, to: destination, minimum: window.minimum))
    }

    private mutating func perform(_ intent: OwnerIntent, _ input: FrameSample) throws -> ManagedWindow? {
        if case .workspace(let n) = intent.command {
            try advance(.navigate(Slot.id(n)), tick: input.tick)
            return selection
        }
        if case .window(let n, let alias) = intent.command {
            let space = Slot.id(n)
            try advance(.navigate(space), tick: input.tick)
            // The launcher names one window. Pick it if it is still on that workspace.
            if let w = members.first(where: { $0.alias == alias }), home(w) == space, exposed(w), selection != w {
                try advance(.pick(w, space), tick: input.tick)
            }
            return selection
        }
        guard let w = intent.target, let slot = home(w), exposed(w) else { throw WMFailure.noTarget }
        if selection != w { try advance(.pick(w, slot), tick: input.tick) }
        switch intent.command {
        case .nudge(let side):
            guard let tree = layout.trees[slot], tree.isFloating(w.id), tree.mask == nil,
                  let display = layout.panel(for: slot),
                  let area = screens.first(where: { $0.panel.id == display.id })?.work,
                  let frame = input.frames[w] else { throw PlanError.refused(.boundary) }
            // Keep the title reachable. Never move a float to a different
            // display, steal it from the other bank or resize it for a nudge.
            let dx = side == .left ? -80 : (side == .right ? 80 : 0)
            let dy = side == .up ? -80 : (side == .down ? 80 : 0)
            let x = dx == 0 ? frame.x : max(area.x, min(frame.x + dx, area.right - min(area.width, frame.width)))
            let y = dy == 0 ? frame.y : max(area.y, min(frame.y + dy, area.bottom - min(area.height, frame.height)))
            floatFrames[w] = frame.offset(x: x, y: y)
        case .move(let side): try advance(.move(w, slot, side), tick: input.tick)
        case .focus(let side): try advance(.focus(w, slot, side), tick: input.tick)
        case .float:
            try advance(.toggleFloat(w, slot), tick: input.tick)
            floatFrames[w] = layout.trees[slot]?.isFloating(w.id) == true ? input.frames[w] : nil
        case .fullscreen: try advance(.toggleFullscreen(w, slot), tick: input.tick)
        case .solo: try advance(.toggleSolo(w, slot), tick: input.tick)
        case .send(let n):
            let destination = Slot.id(n)
            try advance(.send(w, from: slot, to: destination, Placement(pointer: intent.pointer)), tick: input.tick)
            // A native drag can be newer than the planner's original
            // float. Keep it exactly on the same display, including a
            // deliberate overhang. Translate once for a different panel.
            if let free = floatFrames[w] {
                guard let from = layout.panel(for: slot), let to = layout.panel(for: destination)
                else { throw WMFailure.display }
                floatFrames[w] = try floatingFrame(free, for: w, on: to, from: from)
            }
        case .workspace, .window, .close, .launch, .open, .terminal, .launcher: throw WMFailure.unsupported
        }
        return selection
    }

    // An app can hold its window to a shape, such as 16:9 for a video. A member that stayed inside
    // the tile it was asked to fill keeps that size there until its tile or its own size changes.
    // A new window is not a member yet. Its own admission decides between a tile and a float.
    package mutating func keep(_ plan: PendingLayout, _ observed: FrameSample) -> Bool {
        var refused: [ManagedWindow: (tile: Rect, frame: Rect)] = [:]
        for p in plan.placements where p.visible {
            guard let frame = observed.frames[p.window] else { return false }
            if p.verified(frame, screens: screens) { continue }
            guard let tile = plan.tiles[p.window], home(p.window) != nil,
                  frame.width >= 120, frame.height >= 80,
                  frame.x >= tile.x - 1, frame.y >= tile.y - 1,
                  frame.right <= tile.right + 1, frame.bottom <= tile.bottom + 1 else { return false }
            refused[p.window] = (tile, frame)
        }
        kept.merge(refused) { $1 }
        return !refused.isEmpty
    }

    package mutating func commit(_ plan: PendingLayout, observed: FrameSample) throws {
        guard layout == plan.base, lastSequence == plan.priorSequence, lastSequence < plan.input.sequence,
              observed.sequence > plan.input.sequence, observed.tick >= plan.input.tick else { throw WMFailure.stale }
        guard observed.frames.count == plan.placements.count,
              plan.placements.allSatisfy({ p in
                  observed.frames[p.window].map { p.verified($0, screens: screens) } == true
              }) else { throw WMFailure.noReadback }
        self = plan.proposed
        lastSequence = observed.sequence
        lastTick = observed.tick
    }
}
