import Darwin
import DesktopCore
import PlatformSimulator

struct Mismatch: Error, CustomStringConvertible {
    let description: String
}

func require(
    _ condition: @autoclosure () -> Bool, _ message: String, file: StaticString = #fileID, line: UInt = #line
) throws {
    if !condition() { throw Mismatch(description: "\(file):\(line) \(message)") }
}

func rejects<T>(
    _ reason: SimReason, _ work: () throws -> T, file: StaticString = #fileID, line: UInt = #line
) throws {
    do {
        _ = try work()
        throw Mismatch(description: "\(file):\(line) expected \(reason)")
    } catch let error as SimReason {
        try require(error == reason, "expected \(reason), received \(error)", file: file, line: line)
    }
}

let login = SessionID("fixture")
let primary = panel(1, 1)
let external = panel(2, 2)
let owner = window(1)
let left = window(2, "agent.Q", screen: external, x: -1200)
let right = window(3, "agent.Q", screen: external, x: -600)
let wide = window(2, "agent.Q", screen: external, x: -1200, width: 700)
let narrow = window(3, "agent.Q", screen: external, x: -500, width: 500)
let baseline = scene(owner, left, right)
let adjusted = scene(owner, wide, narrow)

func panel(_ number: UInt64, _ generation: UInt64, epoch: UInt64 = 1) -> SimDisplay {
    SimDisplay(number: number, id: DisplayID(session: login, epoch: epoch, generation: generation))
}

func window(
    _ number: UInt64, _ space: String = "owner.9", screen: SimDisplay? = primary, x: Int = 0, width: Int = 600,
    mode: SimWindow.Mode = .tile, visibility: SimWindow.Visibility = .visible,
    generation: UInt64? = nil, birth: UInt64 = 4, session: SessionID = login
) -> SimWindow {
    let ref = WindowID(session: session, epoch: 1, generation: generation ?? number)
    return SimWindow(
        id: SimIdentity(window: number, id: ref, pid: 19, birth: birth), space: SpaceID(space),
        display: screen, frame: SimFrame(x: x, y: 30, width: width, height: 800),
        mode: mode, visibility: visibility)
}

func scene(_ windows: SimWindow...) -> SimScene {
    SimScene(displays: [primary, external], windows: windows)
}

@discardableResult func execute(
    _ executor: inout SimExecutor, _ operation: UInt64, _ target: SimScene,
    _ fault: SimFault = .normal, expecting outcome: SimReceipt.Outcome = .verified,
    file: StaticString = #fileID, line: UInt = #line
) throws -> SimReceipt {
    let command = try executor.prepare(operation: operation, desired: target, against: executor.snapshot.fence)
    let result = executor.issue(command, fault: fault)
    try require(result.outcome == outcome && result.operation == operation, "\(result)", file: file, line: line)
    try require(result.fence == executor.snapshot.fence, "receipt cut", file: file, line: line)
    return result
}

@main enum SimulatorChecks {
    static func main() {
        do {
            switch Array(CommandLine.arguments.dropFirst()) {
            case []: break
            case ["benchmark"]: return try benchmark()
            default: throw Mismatch(description: "usage: halcyon-simulator-check [benchmark]")
            }
            try validation()
            try readback()
            try isolation()
            try stream()
            try coldReset()
            try bounds()
            try lifetimes()
            try handoff()
            try replay()
            print("PASS · R8 simulator · readback, continuity, disjoint work, bounded recovery and rollback")
        } catch {
            print("FAIL \(error)")
            exit(1)
        }
    }
}
