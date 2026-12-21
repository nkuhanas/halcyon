import DesktopCore

package enum PlanReason: String, Sendable, Codable {
    case schema, policy, wrongEpoch, outOfOrder, stalePlan, staleIdentity, duplicateIdentity, ambiguousTarget
    case missingWorkspace, completeMembership, conflictingMembership, treeVersion, invalidTree, capacity
    case displayBinding, displayLoss, conflictingVisibility, topology, scope, suspended, staleAnchor
    case geometry, infeasible, boundary, joinDenied, missingArrival, masked, duplicateEvent
}

package enum PlanError: Error, Equatable, Sendable {
    case refused(PlanReason)
    case needsEvidence(PlanReason)
}

package struct LayoutPolicy: Equatable, Sendable {
    package let banks: [Bank]
    package let externalPrefix: String?
    package let gap, inset: Int
    package let share: Fraction
    package let pointerTTL, revision: UInt64
    package static let ownerBanks = [
        Bank(.laptop, slots: (1...10).map { SpaceID("owner.\($0)") }),
        Bank(.external, slots: (11...20).map { SpaceID("owner.\($0)") }),
    ]
    package init(
        banks: [Bank] = Self.ownerBanks, externalPrefix: String? = nil, gap: Int = 0, inset: Int = 0,
        share: Fraction = .half, pointerTTL: UInt64 = 3, revision: UInt64 = 1
    ) {
        self.banks = banks
        self.externalPrefix = externalPrefix
        self.gap = gap
        self.inset = inset
        self.share = share
        self.pointerTTL = pointerTTL
        self.revision = revision
    }
    func role(_ id: SpaceID) -> Bank.Role? { banks.first { $0.slots.contains(id) }?.role }
    func validate() throws(PlanError) {
        let ids = banks.flatMap(\.slots)
        guard (2...3).contains(banks.count), banks.map(\.role) == Array(Bank.Role.allCases.prefix(banks.count)),
            banks.allSatisfy({ !$0.slots.isEmpty }),
            ids.count <= 4096, Set(ids).count == ids.count, !ids.contains(where: { $0.rawValue.isEmpty }),
            share.valid, revision > 0, externalPrefix?.isEmpty != true,
            (0...PixelRect.limit).contains(gap), (0...PixelRect.limit).contains(inset)
        else { throw .refused(.policy) }
    }
}

package struct ManagedWindow: Hashable, Sendable {
    package let id: WindowID
    package let alias, process, birth: UInt64
    package let minimum: Minimum
    package init(id: WindowID, alias: UInt64, process: UInt64, birth: UInt64, minimum: Minimum = Minimum(1, 1)) {
        self.id = id
        self.alias = alias
        self.process = process
        self.birth = birth
        self.minimum = minimum
    }
    func validate(_ v: LayoutVersion) throws(PlanError) {
        guard id.session == v.session, id.epoch == v.source.epoch else { throw .refused(.wrongEpoch) }
        guard id.generation > 0, process > 0, birth > 0, alias > 0 else { throw .refused(.staleIdentity) }
        guard minimum.valid else { throw .refused(.infeasible) }
    }
}

package struct Panel: Equatable, Sendable {
    package let id: DisplayID
    package let number: UInt64
    package let model: String
    package let builtIn, main: Bool
    package let scale: Int
    package let usable: PixelRect
    package init(
        id: DisplayID, number: UInt64, model: String, builtIn: Bool, main: Bool, scale: Int, usable: PixelRect
    ) {
        self.id = id
        self.number = number
        self.model = model
        self.builtIn = builtIn
        self.main = main
        self.scale = scale
        self.usable = usable
    }
}

package struct PointerSample: Equatable, Sendable {
    package let display: DisplayID
    package let x, y: Int
    package let at: Tick
    package init(_ x: Int, _ y: Int, on display: DisplayID, at: Tick) {
        self.display = display
        self.x = x
        self.y = y
        self.at = at
    }
}

package struct Placement: Equatable, Sendable {
    package let direction: Side?
    package let anchor: WindowID?
    package let required: Bool
    package let pointer: PointerSample?
    package init(direction: Side? = nil, anchor: WindowID? = nil, required: Bool = false, pointer: PointerSample? = nil) {
        self.direction = direction
        self.anchor = anchor
        self.required = required
        self.pointer = pointer
    }
}

package struct LayoutVersion: Equatable, Sendable {
    package var session: SessionID
    package var source: Stamp
    package var revision, topology, navigation, policy: UInt64
    package var tick: Tick
}

package struct VisibleSlot: Hashable, Sendable {
    package let display: DisplayID
    package let space: SpaceID
    package init(_ display: DisplayID, _ space: SpaceID) {
        self.display = display
        self.space = space
    }
}

package struct TreeEvidence: Equatable, Sendable {
    package var version: UInt64
    package var members: Set<ManagedWindow>
    package var membership, geometry: Quality
    package init(version: UInt64, members: Set<ManagedWindow>, membership: Quality, geometry: Quality) {
        self.version = version
        self.members = members
        self.membership = membership
        self.geometry = geometry
    }
}

package enum Inventory: Equatable, Sendable {
    case trees([SpaceID: TreeEvidence])
    case projection(Projection)
}

package struct Arrival: Equatable, Sendable {
    package let window: ManagedWindow
    package let space: SpaceID
    package let eligible: Bool
    package init(_ window: ManagedWindow, in space: SpaceID, eligible: Bool = true) {
        self.window = window
        self.space = space
        self.eligible = eligible
    }
}

// One coherent cut before an edit. An arrival is a pending, unadopted instance,
// separate from the complete confirmed inventory. Focus hints confer no rights.
package struct LayoutObservation: Equatable, Sendable {
    package var schema: UInt64 = 1
    package var base: LayoutVersion
    package var stamp: Stamp
    package var tick: Tick
    package var topology: Quality
    package var visible: Set<VisibleSlot>
    package var inventory: Inventory
    package var arrivals: [Arrival]
    package var history: [WindowID]
    package var focused: WindowID?

    package init(
        base: LayoutVersion, stamp: Stamp, tick: Tick, topology: Quality, visible: Set<VisibleSlot>,
        inventory: Inventory, arrivals: [Arrival] = [], history: [WindowID] = [], focused: WindowID? = nil
    ) {
        self.base = base
        self.stamp = stamp
        self.tick = tick
        self.topology = topology
        self.visible = visible
        self.inventory = inventory
        self.arrivals = arrivals
        self.history = history
        self.focused = focused
    }
}

package enum Mask: Equatable, Sendable {
    case fullscreen(WindowID), solo(WindowID)
    package var target: WindowID {
        switch self {
        case .fullscreen(let id), .solo(let id): id
        }
    }
}

package enum LayoutEdit: Equatable, Sendable {
    case insert(ManagedWindow, SpaceID, Placement)
    case remove(ManagedWindow, SpaceID)
    case resize(ManagedWindow, SpaceID, Fraction)
    case focus(ManagedWindow, SpaceID, Side)
    case move(ManagedWindow, SpaceID, Side)
    case pick(ManagedWindow, SpaceID)
    case send(ManagedWindow, from: SpaceID, to: SpaceID, Placement)
    case toggleFloat(ManagedWindow, SpaceID)
    case toggleSolo(ManagedWindow, SpaceID)
    case toggleFullscreen(ManagedWindow, SpaceID)
    case navigate(SpaceID)
    case screens([Panel])
    case allocate(SpaceID, DisplayID)
    case suspend(SpaceID, keepFold: Bool = false)
}

package struct LayoutIntent: Equatable, Sendable {
    package let cause: UInt64
    package let expected: LayoutVersion
    package let edit: LayoutEdit
    package init(cause: UInt64, expected: LayoutVersion, edit: LayoutEdit) {
        self.cause = cause
        self.expected = expected
        self.edit = edit
    }
}

package enum PlanNote: String, Equatable, Sendable {
    case staleHint, noPointer, minimumClamped, reanchored, displaySuspended
}

package struct PlacedWindow: Equatable, Sendable {
    package let window: ManagedWindow
    package let home: SpaceID
    package let display: DisplayID?
    package let displayNumber: UInt64?
    package let frame: PixelRect?
    package let visible, floating: Bool
}

package struct WindowEdit: Equatable, Sendable {
    package let before, after: PlacedWindow?
}

// A proposal is a value. Even an in-memory consumer rechecks the entire cut.
// The only attention represented here is the owner's logical selection.
package struct LayoutPlan: Sendable {
    package let intent: LayoutIntent
    package let next: LayoutState
    package let changes: [WindowEdit]
    package let notes: [PlanNote]
    package let side: Side?
    let prior: LayoutState
    let input: LayoutObservation

    package func applying(to state: LayoutState, observation: LayoutObservation, policy: LayoutPolicy)
        throws(PlanError) -> LayoutState
    {
        guard state == prior, input == observation, policy == prior.policy else { throw .refused(.stalePlan) }
        return next
    }
}
