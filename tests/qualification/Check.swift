import DesktopCore
import Foundation

enum Failure: Error, CustomStringConvertible {
    case mismatch(String)
    var description: String {
        switch self {
        case .mismatch(let message): message
        }
    }
}
func check(
    _ valid: @autoclosure () -> Bool, _ message: String, file: StaticString = #fileID, line: UInt = #line
) throws {
    if !valid() { throw Failure.mismatch("\(file):\(line) \(message)") }
}
func fixture(_ name: String) throws -> Data {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()
    return try Data(contentsOf: root.appendingPathComponent(name))
}
@main struct Check {
    static func main() {
        do {
            try run(Array(CommandLine.arguments.dropFirst()))
        } catch {
            FileHandle.standardError.write(Data("FAIL \(error)\n".utf8))
            exit(1)
        }
    }
    static func run(_ args: [String]) throws {
        if args.first == "local" { return try localLab(Array(args.dropFirst())) }
        switch args {
        case [], ["core"]:
            try replay()
            try properties()
            try adapterCases()
            try ordinalCases()
            try finiteCases()
            try groupExitCases()
            try schedulerCases()
            try cursorCases()
            try feedCases()
        case ["--observation-worker"]: try fixtureWorker()
        case ["watchdog-stop"]: try watchdogCase(retry: false)
        case ["watchdog-retry"]: try watchdogCase(retry: true)
        case ["finite"]: try finiteCases()
        case ["ordinal"]: try ordinalCases()
        case ["finite-worker"]: try finiteWorkerCases()
        case ["oracle"]: try oracle()
        case ["sanitized-session"]: try sanitizedSession()
        case ["costs"]:
            try measureCore()
            try measurePressure()
        default: throw Failure.mismatch("unknown qualification suite")
        }
    }
}
