// No framework imports. Only the boundary that samples time owns a clock.
package typealias Tick = UInt64
package protocol ObservationClock: Sendable {
    func now() -> Tick
}

package struct Key<Kind>: Hashable, Sendable, Codable, Comparable {
    package let rawValue: String
    package init(_ rawValue: String) { self.rawValue = rawValue }
    package static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
    package init(from decoder: any Decoder) throws {
        rawValue = try decoder.singleValueContainer().decode(String.self)
    }
    package func encode(to encoder: any Encoder) throws {
        var value = encoder.singleValueContainer()
        try value.encode(rawValue)
    }
}

package enum Workspace {}
package enum Display {}
package enum Window {}
package enum Session {}
package enum Principal {}
package enum Provider {}

package typealias SpaceID = Key<Workspace>
package typealias SessionID = Key<Session>
package typealias PrincipalID = Key<Principal>
package typealias SourceID = Key<Provider>

// A ref is usable only with this session and epoch. Never expose raw OS aliases to a client.
package struct Instance<Kind>: Hashable, Sendable, Codable {
    package let session: SessionID
    package let epoch: UInt64
    package let generation: UInt64
    package init(session: SessionID, epoch: UInt64, generation: UInt64) {
        self.session = session
        self.epoch = epoch
        self.generation = generation
    }
    package var label: String { "\(session.rawValue)/\(epoch)/\(generation)" }
}
package typealias DisplayID = Instance<Display>
package typealias WindowID = Instance<Window>

package enum SpaceKind: String, Sendable, Codable {
    case owner, internalCandidate, additional, allocated
}
package struct Space: Hashable, Sendable, Codable {
    package let id: SpaceID
    package let kind: SpaceKind
    package init(_ id: SpaceID, _ kind: SpaceKind) {
        self.id = id
        self.kind = kind
    }
}
package struct Bank: Sendable, Equatable {
    // External roles follow the arrangement left to right. A missing display
    // folds its bank onto the previous one.
    package enum Role: String, Sendable, Codable, CaseIterable { case laptop, external, secondExternal }
    package let role: Role
    package let slots: [SpaceID]
    package init(_ role: Role, slots: [SpaceID]) {
        self.role = role
        self.slots = slots
    }
}

package struct DesktopPolicy: Sendable {
    package let banks: [Bank]
    package let slots: [SpaceID]
    package let owner: Set<SpaceID>
    package let limits: [Facet: Tick]

    package init(banks: [Bank], lifetimes: [Facet: Tick]) throws {
        let ids = banks.flatMap(\.slots)
        guard !ids.isEmpty, ids.count == Set(ids).count, ids.count <= 4096,
            banks.allSatisfy({ !$0.slots.isEmpty }),
            ids.allSatisfy({ !$0.rawValue.isEmpty && $0.rawValue.utf8.count <= 64 }),
            Facet.allCases.allSatisfy({ (1...3_600_000_000_000).contains(lifetimes[$0] ?? 0) })
        else { throw Reason.invalidPolicy }
        self.banks = banks
        slots = ids
        owner = Set(ids)
        limits = lifetimes
    }
}

// These are separate restriction axes. A workspace grant does not imply access to its display.
package struct ViewScope: Sendable {
    package let spaces: Set<SpaceID>?
    package let topology: Bool
    package let instances: Bool
    package init(spaces: Set<SpaceID>? = nil, topology: Bool = true, instances: Bool = true) {
        self.spaces = spaces
        self.topology = topology
        self.instances = instances
    }
    package func allows(_ id: SpaceID) -> Bool { spaces?.contains(id) ?? true }
}

package enum Reason: String, Error, Codable, Sendable, CaseIterable {
    case invalidPolicy, absent, disabled, unreachable, timeout, outputLimit, malformed, incompatible
    case missingSlot, duplicateIdentity, ambiguousFocus, inconsistentAssignment, unconfirmedWindow
    case missingDisplay, wrongEpoch, outOfOrder, unknown, invalidated, expired, reseedRequired
    case unauthorized, unavailable, unsupported, busy, cancelled, superseded, revoked
    case noSession, alreadyRunning, protocolError, disconnected, contextChanged, resourceLimit
    case staleCursor, timedOutClient, providerSlow, interrupted, identityChanged
    case indirectPublication, configuredAssignment, focusHint, incompleteInventory, untrustedPublication, providerExit
}
package enum Quality: String, Codable, Sendable {
    case verified, partial, conflicting, stale, unavailable
}
package enum Facet: String, Codable, CaseIterable, Sendable {
    case backend, topology, placement, focus, membership
}

package struct Stamp: Codable, Sendable, Equatable {
    package let epoch: UInt64
    package let sequence: UInt64
    package init(epoch: UInt64, sequence: UInt64) {
        self.epoch = epoch
        self.sequence = sequence
    }
}
package struct Pending: Sendable, Equatable {
    package let stamp: Stamp
    package let started: Tick
    package let invalidation: UInt64
}

// Token, process and incarnation are short-lived provider aliases. They stay inside the observer.
package struct PanelSample: Equatable, Codable, Sendable {
    package let token: UInt32
    package let builtIn: Bool
    package let main: Bool
    package let x, y, width, height: Int
    package init(_ token: UInt32, builtIn: Bool, main: Bool, x: Int, y: Int, width: Int, height: Int) {
        self.token = token
        self.builtIn = builtIn
        self.main = main
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}
package struct PlacementSample: Equatable, Codable, Sendable {
    package let space: Space
    package let display: UInt32
    package let visible: Bool
    package init(_ space: Space, display: UInt32, visible: Bool) {
        self.space = space
        self.display = display
        self.visible = visible
    }
}
package struct WindowSample: Equatable, Codable, Sendable {
    package let token: UInt64
    package let process: Int32
    package let incarnation: UInt64
    package let space: SpaceID
    package init(_ token: UInt64, process: Int32, incarnation: UInt64, space: SpaceID) {
        self.token = token
        self.process = process
        self.incarnation = incarnation
        self.space = space
    }
}

package enum Reading<Value: Codable & Sendable>: Codable, Sendable {
    case value(Value, at: Tick)
    // A publication or event can carry useful values without proving a complete snapshot.
    // The original publication may predate the current request. A re-read cannot renew it.
    case reported(Value, at: Tick, priorAge: Tick, reason: Reason)
    case failed(Reason)
    case conflict(Reason)
    case incomplete(Reason)
    package var value: Value? {
        switch self {
        case .value(let v, _), .reported(let v, _, _, _): return v
        default: return nil
        }
    }
    package var indirect: Bool {
        if case .reported = self { return true }
        return false
    }
}

package struct Observation: Codable, Sendable {
    package var version: Reading<String>
    package var displays: Reading<[PanelSample]>
    package var placement: Reading<[PlacementSample]>
    package var focus: Reading<SpaceID>
    package var windows: Reading<[WindowSample]>
    // A separate assertion from an upstream summary, never derived from a partial set of windows.
    package var publishedCounts: [SpaceID: Int]?
    package init(
        version: Reading<String>, displays: Reading<[PanelSample]>, placement: Reading<[PlacementSample]>,
        focus: Reading<SpaceID>, windows: Reading<[WindowSample]>
    ) {
        self.version = version
        self.displays = displays
        self.placement = placement
        self.focus = focus
        self.windows = windows
    }
    package init(failure: Reason) {
        self.init(
            version: .failed(failure), displays: .failed(failure), placement: .failed(failure),
            focus: .failed(failure), windows: .failed(failure))
    }
}
