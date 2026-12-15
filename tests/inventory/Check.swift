import DesktopCore
import Foundation
import NativeObservation
import WindowInventory

struct CheckError: Error, CustomStringConvertible {
    let description: String
    init(_ message: String, file: StaticString = #fileID, line: UInt = #line) {
        description = "\(file):\(line) \(message)"
    }
}

func check(
    _ value: @autoclosure () throws -> Bool, _ message: String,
    file: StaticString = #fileID, line: UInt = #line
) throws {
    if try !value() { throw CheckError(message, file: file, line: line) }
}

@main enum Checks {
    @MainActor static func main() async {
        do {
            let args = Array(CommandLine.arguments.dropFirst())
            if args == ["benchmark"] { try benchmark(); return }
            if args.count == 2, args[0] == "idle", let seconds = Int(args[1]), (1...3_600).contains(seconds) {
                try await idle(seconds: seconds)
                return
            }
            if args.count == 3, args[0] == "activity", let seconds = Int(args[1]), (1...600).contains(seconds),
               let size = Int(args[2]), let hints = [30: 25, 150: 250, 1_000: 2_500][size] {
                try await activity(seconds: seconds, windows: size, hints: hints)
                return
            }
            guard args.isEmpty else {
                throw CheckError("usage: halcyon-inventory-check [benchmark|idle SECONDS|activity SECONDS 30|150|1000]")
            }
            try inventoryChecks()
            try metadataChecks()
            print("PASS inventory · generation, ambiguity, visibility, expiry, process restart, display churn and gaps")
            try providerChecks()
            print("PASS shared rail · 11 modules, 128 consumers, bounded demand, stale and unavailable evidence")
            try lifecycleChecks()
            print("PASS native session · injected sources, subscribe before seed, coalescing, stalls, teardown and restart")
        } catch {
            FileHandle.standardError.write(Data("FAIL · \(error)\n".utf8))
            exit(1)
        }
    }
}
