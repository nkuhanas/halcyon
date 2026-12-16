import Darwin
import Foundation

let args = CommandLine.arguments
signal(SIGPIPE, SIG_IGN)
do {
    if args.count == 4 && args[1] == "--peer" {
        try peer(args[2], args[3])
        exit(0)
    }
    try checkDesk()
    try checkRecovery()
    try checkAbandoned()
} catch {
    if args.count == 1 { print("FAIL · \(error)") }
    exit(1)
}
