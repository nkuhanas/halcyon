import ClipboardServices
import Foundation
import MachineServices
import SuiteLink
import SuiteModel

struct ServiceFailure: Error { let reason: String }

func check(_ condition: @autoclosure () throws -> Bool, _ reason: String) throws {
    guard try condition() else { throw ServiceFailure(reason: reason) }
}

@main enum ServiceChecks {
    static func main() {
        do {
            switch Array(CommandLine.arguments.dropFirst()) {
            case []: try run()
            case ["benchmark"]: try benchmark()
            case ["--private-files"]: try privateFiles()
            case ["--live-idle"]: try inspectLease()
            default: exit(EX_USAGE)
            }
        } catch {
            FileHandle.standardError.write(Data("Service checks failed · \(error)\n".utf8))
            exit(1)
        }
    }

    static func run() throws {
        try checkPower()
        try checkClipboard()
        try checkShelf()
        try checkSystem()
        try checkTransport()
    }
}
