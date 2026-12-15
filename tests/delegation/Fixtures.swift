import Delegation
import DesktopCore

struct Failure: Error, CustomStringConvertible {
    let description: String

    init(_ message: String, file: StaticString = #fileID, line: UInt = #line) {
        description = "\(file):\(line) \(message)"
    }
}

func expect(
    _ condition: @autoclosure () -> Bool, _ message: String = "unexpected result",
    file: StaticString = #fileID, line: UInt = #line
) throws {
    guard condition() else { throw Failure(message, file: file, line: line) }
}

func require<T>(_ value: T?, file: StaticString = #fileID, line: UInt = #line) throws -> T {
    guard let value else { throw Failure("missing value", file: file, line: line) }
    return value
}

func admission(_ offer: LeaseOffer, file: StaticString = #fileID, line: UInt = #line) throws -> UInt64 {
    guard case .admitted(let id) = offer else { throw Failure("refused \(offer)", file: file, line: line) }
    return id
}

let login = SessionID("L3")

func window(_ generation: UInt64, birth: UInt64 = 6) -> LeaseWindow {
    LeaseWindow(id: WindowID(session: login, epoch: 1, generation: generation), birth: birth)
}

let x = window(11)
let y = window(12)
let owner = window(1, birth: 1)

func scope(
    _ index: UInt64 = 0, display: UInt64? = nil, allocation: UInt64? = nil,
    workspace: String? = nil, generation: UInt64 = 5, targets: Set<LeaseWindow>? = nil
) -> LeaseScope {
    LeaseScope(
        allocation: allocation ?? (8 + index),
        display: DisplayID(session: login, epoch: 1, generation: display ?? (2 + index)),
        workspace: SpaceID(workspace ?? (index == 0 ? "Q" : "Q\(index)")), workspaceGeneration: generation,
        windows: targets ?? [window(index * 2 + 11), window(index * 2 + 12)])
}

func identity(
    _ broker: inout DelegationBroker, _ index: UInt64 = 0, attempt: UInt64 = 4,
    agent: String? = nil, session: String? = nil
) -> FixtureIdentity {
    broker.issueIdentity(
        principal: PrincipalID(agent ?? (index == 0 ? "A" : "B\(index)")), project: "J", task: "T",
        attempt: attempt, session: SessionID(session ?? (index == 0 ? "U" : "U\(index)")))
}

func enroll(
    _ broker: inout DelegationBroker, _ index: UInt64 = 0, expires: Tick = 100,
    rights: Set<LeaseAction> = LeaseAction.background
) throws -> LeaseChannel {
    let credential = identity(&broker, index)
    return try require(
        broker.enroll(identity: credential, scope: scope(index), expires: expires, allowed: rights))
}

func checkAccounting(_ broker: DelegationBroker, unresolved: Int = 0) throws {
    let c = broker.totals
    try expect(c.offered == c.denied + c.admitted + c.duplicate, "lost offer")
    try expect(c.unresolved == unresolved, "missing terminal outcomes")
    try expect(c.issued == c.verified + c.unknown + broker.receipts.filter { $0.status == .issued }.count)
    try expect(
        broker.reservations
            == broker.receipts.filter { $0.finishedAt == nil }.reduce(0) { $0 + $1.targets.count })
}

// Content-free owner model. The same dispatch path could steal attention or
// route a key to a different process if an attempted global action leaked.
struct Owner: Equatable {
    var app = "O"
    var key = owner
    var slot = 9
    var pointerX = 100, pointerY = 220
    var pasteboard = 13
    var route = "editor"
    var tree = [owner, window(2, birth: 1)]
    var delivered: [Tick] = []

    mutating func input(_ tick: Tick) {
        guard app == "O", key == owner, route == "editor" else { return }
        delivered.append(tick)
    }
}

struct World {
    var primary = Owner()
    var revision: UInt64 = 1
    var models: [LeaseWindow: UInt64] = [x: 1, y: 1, owner: 999]
    var frame: [Int] = [400, 0, 400, 500]
    var issues: [LeaseAction] = []
    var captureCount = 0

    mutating func issue(_ action: LeaseAction, _ target: LeaseWindow = x) {
        issues.append(action)
        revision += 1
        switch action {
        case .layout:
            if target == x { frame = [0, 0, 400, 500] }
            if target == owner { primary.tree.reverse() }
        case .editModel: models[target] = revision
        case .type: primary.route = "agent"
        case .activate, .focus: primary.app = "agent"
        case .pointer: primary.pointerX += 1
        case .clipboard: primary.pasteboard += 1
        case .capture: captureCount += 1
        default: break
        }
    }
}

// A full placement intent even in tests that exercise only a scheduling edge.
let initialCut = Stamp(epoch: 1, sequence: 1)
let freshCut = Stamp(epoch: 1, sequence: 2)
let beforeMove = LeasePlacement(x: 400, y: 0, width: 400, height: 500, visible: true, floating: false)
let afterMove = LeasePlacement(x: 0, y: 0, width: 400, height: 500, visible: true, floating: false)

func move(_ targets: Set<LeaseWindow>) -> LeaseIntent {
    let changes = Dictionary(
        uniqueKeysWithValues: targets.map { ($0, LeaseChange(before: beforeMove, after: afterMove)) })
    let anchor = targets.min { $0.id.generation < $1.id.generation } ?? x
    return .move(anchor, .left, changes: changes)
}
