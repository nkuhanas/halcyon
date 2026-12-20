import Darwin
import Foundation

do {
    let args = Array(CommandLine.arguments.dropFirst())
    switch args {
    case []:
        try policies()
        try profileStore()
        scrollEvents(benchmark: false)
        try settingsState()
        try operationsState()
    case let args where args.count == 2 && args[0] == "render":
        try renderSettings(URL(fileURLWithPath: args[1]))
    case ["benchmark"]: scrollEvents(benchmark: true)
    default: exit(64)
    }
} catch {
    print("FAIL ·", error)
    exit(1)
}
