import Darwin
import DesktopCore
import Foundation
import LocalSystem

@main enum DelegationIPCChecks {
    static func main() {
        do {
            switch Array(CommandLine.arguments.dropFirst()) {
            case ["--broker-child"]: try Broker().start(inheritedControl())
            case ["--agent-child"]:
                var agent = try Client(inheritedControl())
                try agent.run()
            case []:
                try schedule(trace: false)
                try negatives()
            case ["benchmark"]: try benchmark()
            case ["benchmark", "uncached"]: try benchmark(cache: false)
            case ["trace"]: try schedule(trace: true)
            default: throw Problem("usage: halcyon-delegation-ipc-check [trace|benchmark [uncached]]")
            }
        } catch {
            let detail = (error as? Problem)?.description ?? String(describing: type(of: error))
            let reason = (error as? Reason)?.rawValue ?? "failed"
            FileHandle.standardError.write(Data("FAIL \(detail) · \(reason)\n".utf8))
            exit(1)
        }
    }
}
