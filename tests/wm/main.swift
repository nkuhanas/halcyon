import Darwin
import Foundation
import WindowSession

let args = CommandLine.arguments
signal(SIGPIPE, SIG_IGN)
do {
    if args.count == 4 && args[1] == "--peer" {
        try peer(args[2], args[3])
        exit(0)
    }
    if args.dropFirst().elementsEqual(["bindings"]) {
        for key in Shortcut.all { print("\(key.name)\t\(key.command.route)") }
        exit(0)
    }
    guard args.count == 1 else { exit(64) }
    try checkDesk()
    try checkLaunch()
    try checkTransactions()
    try checkRecovery()
    try checkAbandoned()
} catch {
    if args.count == 1 { print("FAIL · \(error)") }
    exit(1)
}
