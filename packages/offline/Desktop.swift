import DesktopCore
import WindowPlanner
import Delegation
import PlatformSimulator

enum Fixture {
    static let login = SessionID("offline.L3")
    static let agent = SpaceID("agent.Q")
    static let primary = Panel(
        id: DisplayID(session: login, epoch: 1, generation: 1), number: 1, model: "Laptop",
        builtIn: true, main: true, scale: 2, usable: PixelRect(0, 68, 3024, 1822))
    static func secondary(_ generation: UInt64) -> Panel {
        Panel(id: DisplayID(session: login, epoch: 1, generation: generation), number: 2, model: "External",
              builtIn: false, main: false, scale: 1, usable: PixelRect(-1600, 34, 1600, 966))
    }
    static func slot(_ number: Int) -> SpaceID { SpaceID("owner.\(number)") }
    static func number(_ space: SpaceID) -> Int? {
        guard space.rawValue.hasPrefix("owner.") else { return nil }
        return Int(space.rawValue.dropFirst(6))
    }
    static func window(_ n: UInt64, process: UInt64? = nil, birth: UInt64 = 6) -> ManagedWindow {
        ManagedWindow(
            id: WindowID(session: login, epoch: 1, generation: n),
            alias: n, process: process ?? 100 + n, birth: birth, minimum: Minimum(180, 115))
    }

    static func initial() throws -> DesktopMachine {
        let editor = window(1), terminal = window(2)
        let first = WorkspaceTree(
            space: Space(slot(9), .owner), root: 1,
            nodes: [1: .branch(.horizontal, .half, 2, 3), 2: .leaf(editor), 3: .leaf(terminal)],
            history: [editor.id, terminal.id])
        let other = WorkspaceTree(
            space: Space(slot(14), .owner), root: 1,
            nodes: [1: .branch(.horizontal, Fraction(11, 20), 2, 3), 2: .leaf(window(3)), 3: .leaf(window(4))],
            history: [window(3).id])
        let agentTree = WorkspaceTree(
            space: Space(agent, .allocated), root: 1, nodes: [
                1: .branch(.horizontal, .half, 2, 3), 2: .leaf(window(12)),
                3: .branch(.vertical, .half, 4, 5), 4: .leaf(window(11)), 5: .leaf(window(13)),
            ], history: [window(11).id])
        let park = WorkspaceTree(space: Space(SpaceID("internal.park"), .internalCandidate))
        let solo = WorkspaceTree(space: Space(SpaceID("internal.solo.9"), .internalCandidate))
        return try DesktopMachine(seed: LayoutState(
            session: login, epoch: 1, policy: LayoutPolicy(gap: 12, inset: 12),
            panels: [primary, secondary(2)], seeds: [first, other, agentTree, park, solo],
            remembered: [.external: slot(14)], selected: slot(9)))
    }
}

struct PendingLayout: Sendable {
    let channel: LeaseChannel
    let grant: LeaseScope
    let id: UInt64
    let proposal: Prepared
}

struct UnconfirmedModel: Sendable {
    let channel: LeaseChannel
    let id: UInt64
    let target: LeaseWindow
}

// The sole sequential state owner for presentation, replay and offline checks.
// No timer, worker, observer or UI object is installed by constructing it.
package struct DesktopSession: Sendable {
    package static let duration = 120
    package internal(set) var scenario: Scenario
    package internal(set) var paused = true
    package internal(set) var tick = 0
    var horizon = Self.duration
    package internal(set) var inputs = EditorInputs()
    package var ownerTicks: Int { inputs.delivered }
    package internal(set) var yazi = SimulatedYazi()
    package internal(set) var providers = FixtureProviders()
    package internal(set) var broker = DelegationBroker(login: Fixture.login, startingGeneration: 7)
    var machine: DesktopMachine
    var content: [UInt64: WindowContent] = [
        1: .init(kind: .editor, title: "Planner.swift", detail: "Draft · line 42"),
        2: .init(kind: .ghostty, title: "Ghostty", detail: "Local shell"),
        3: .init(kind: .terminal, title: "tmux", detail: "Build · pane 3"),
        4: .init(kind: .notes, title: "Notes", detail: "Offline checklist"),
        11: .init(kind: .agent, title: "Agent editor", detail: "Task T · draft"),
        12: .init(kind: .terminal, title: "Build", detail: "Fixture runner"),
        13: .init(kind: .notes, title: "Review", detail: "Task T · checks"),
    ]
    var events: [SceneEvent] = []
    var task = TaskContext(presentation: Fixture.window(3).id)
    var nextWindow: UInt64 = 14
    var displayGeneration: UInt64 = 2
    var launch: LaunchTicket?
    var nextTicket: UInt64 = 1
    var lease: LeaseChannel?
    var inspectionCursor: LeaseCursor?
    var grant: LeaseScope?
    var leaseBaseline: LeaseTotals?
    var currentAttempt: UInt64 = 3
    var models = ModelStore()
    var key: UInt64 = 0
    var waiting: PendingLayout?
    var lost: UnconfirmedModel?
    // Exactly one platform transaction can hold this one allocated tree.
    var delayedLayout: (job: PendingLayout, receipt: SimReceipt)?
    var heldLayout: LayoutHold?
    var suspended = false
    var scriptedGrant: UInt64?
    var scriptedDetach = false
    var scriptedRecovery: SimFence?
    package internal(set) var cleanupPending = false
    var preserveFold = false

    package var state: LayoutState { machine.state }
    package var platform: SimSnapshot { machine.platform.snapshot }
    package var readback: SimScene { machine.platform.readback }
    package var platformWrites: UInt64 { machine.platform.writeCount }
    package var taskProgress: Int { task.progress }
    package var activeLease: Bool { lease.map { broker.active($0) } ?? false }
    package var selectedWindow: ManagedWindow? {
        guard let tree = state.trees[state.selected], let id = tree.selected else { return nil }
        return tree.window(id)
    }

    package init(scenario: Scenario = .sandbox) {
        self.scenario = scenario
        do { machine = try Fixture.initial() }
        catch { preconditionFailure("Invalid compiled fixture \(error)") }
        providers.subscribe(Set(Module.allCases))
        record(.info, "Workspace ready", "All applications, displays and telemetry are simulated.")
        if scenario == .revocation || scenario == .success {
            dispatch(.allocate)
            scriptedGrant = lease?.generation
        }
        refreshProviders()
    }

    package mutating func send(_ command: DesktopCommand) {
        switch command {
        case .scenario(let scene): self = DesktopSession(scenario: scene)
        case .reset: self = DesktopSession(scenario: scenario)
        case .replay:
            self = DesktopSession(scenario: scenario)
            paused = false
        case .playPause:
            if tick == horizon { self = DesktopSession(scenario: scenario) }
            paused.toggle()
        case .next:
            paused = true
            step()
        case .tick:
            guard !paused else { return }
            step()
        case .ownerInput: deliver(editorInput())
        case .run(let action): dispatch(action)
        case .invoke(let id): route(Registry.byID[id])
        case .chord(let position): route(Registry.byPosition[position])
        }
        refreshProviders()
    }

    mutating func record(_ status: EventStatus, _ title: String, _ detail: String) {
        if events.count == 64 { events.removeLast() }
        events.insert(SceneEvent(tick: tick, status: status, title: title, detail: detail), at: 0)
    }

    mutating func dispatch(_ action: DesktopAction) { route(Registry.route(action)) }

    private mutating func route(_ route: Route?) {
        guard let route, let action = route.action else {
            record(.refused, route?.title ?? "Unsupported request", route?.warning ?? "No matching offline route.")
            return
        }
        do { try perform(action, title: route.title) }
        catch let error as PlanError {
            switch error {
            case .refused(let reason):
                let detail = switch reason {
                case .infeasible: "The split would violate a window minimum or leave too little room."
                case .boundary: "No split or neighbor is available in that direction."
                case .masked: "Exit the current solo or fullscreen view first."
                case .scope, .suspended: "This workspace is outside your current allocation."
                case .stalePlan, .staleAnchor, .staleIdentity: "The target changed before placement."
                default: "Plan refused · \(reason.rawValue)"
                }
                record(.refused, route.title, detail)
            case .needsEvidence(let reason): record(.refused, route.title, "Missing evidence · \(reason.rawValue)")
            }
        } catch {
            record(.refused, route.title, String(describing: error))
        }
    }

    mutating func refreshProviders() {
        let snapshot = platform
        let quality: Freshness = snapshot.completeMembership ? .current
            : (snapshot.status.quality == .partial ? .stale : .unknown)
        providers.update(at: tick, revision: snapshot.cursor.sequence, coverage: quality)
    }
}
