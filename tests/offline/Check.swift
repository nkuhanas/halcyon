import Foundation
import OfflineDesktop

@main enum Checks {
    static func main() {
        do {
            switch Array(CommandLine.arguments.dropFirst()) {
            case ["benchmark"]: try costs(short: false)
            case ["stress"]:
                try mixed(runs: 125)
                try mixed(runs: 125, exerciseHolds: true)
            case ["soak"]: try mixed(runs: 1_250)
            case ["latency"]: try costs(short: true)
            case ["trace-json"]: try inputTrace()
            case ["trace"]:
                try verifyScenario(.revocation, trace: true)
                try verifyScenario(.success, trace: true)
            case ["chords"]:
                let scene = DesktopSession().scene
                let routes = Dictionary(uniqueKeysWithValues: scene.actions.map { ($0.title, $0.id) })
                let rows = scene.chords.map {
                    ["position": String($0.position), "label": $0.label, "transport": $0.transport,
                     "title": $0.action, "route": routes[$0.action] ?? "", "warning": $0.warning ?? ""]
                }
                print(String(decoding: try JSONEncoder().encode(rows), as: UTF8.self))
            case []:
                try verifyScenario(.revocation)
                try verifyScenario(.success)
                print("PASS · two 120-tick controls, exact layout, receipts, independent readback and replay")
                try inputAccounting()
                try inspectionChecks()
                try grantPalette()
                try interruptedRecoveryReel()
                try foldedExpiry()
                try failures()
                try adapterBarriers()
                try modelRecovery()
                try interruptedQueue()
                try recoveryGrid()
                try reflowDuringRevocation()
                print("PASS · partial application, revocation, replacement, expiry, blocked cleanup, recovery")
                try applications()
                try controlParity()
                try providerCoverage()
                try mixed(runs: 5)
                try mixed(runs: 5, exerciseHolds: true)
                print("PASS · Yazi, delayed Ghostty, tmux, both banks, all 83 routes, 11 shared modules")
            default: throw CheckFailure("usage: halcyon-desktop-check [trace|trace-json|chords|stress|soak|benchmark|latency]")
            }
        } catch {
            FileHandle.standardError.write(Data("FAIL · \(error)\n".utf8))
            exit(1)
        }
    }
}
