import Darwin

@main struct DelegationChecks {
    static func main() {
        do {
            switch Array(CommandLine.arguments.dropFirst()) {
            case []:
                try runTrace(verbose: false)
                try successControl()
                try authorityCases()
                try dispatchCases()
                try replayCases()
                try reservationCases()
                try capacityCases()
                try isolationCases()
                try pressureCases()
            case ["benchmark"]:
                try benchmark()
            case ["trace"]:
                try runTrace(verbose: true)
            default:
                print("usage: halcyon-delegation-check [trace|benchmark]")
                exit(64)
            }
        } catch {
            print("FAIL \(error)")
            exit(1)
        }
    }
}
