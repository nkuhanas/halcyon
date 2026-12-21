import Darwin
import DesktopProfile
import Foundation
import WindowSession

let args = CommandLine.arguments
signal(SIGPIPE, SIG_IGN)
do {
    if args.count == 3 && args[1] == "--check-held" {
        try checkHeldInChild(URL(fileURLWithPath: args[2]))
        exit(0)
    }
    if args.count == 4 && args[1] == "--peer" {
        try peer(args[2], args[3])
        exit(0)
    }
    if args.count == 4, args[1] == "benchmark", let count = Int(args[2]), let cycles = Int(args[3]),
       (20...96).contains(count), (1...500).contains(cycles) {
        try benchmark(windows: count, iterations: cycles)
        exit(0)
    }
    if args.dropFirst().elementsEqual(["benchmark-selections"]) {
        try benchmarkSelections()
        exit(0)
    }
    if args.dropFirst().elementsEqual(["benchmark-floats"]) {
        try benchmarkFloats()
        exit(0)
    }
    if args.dropFirst().elementsEqual(["routes"]) {
        let profile = try DesktopProfile.decode(FileHandle.standardInput.readData(ofLength: 32_769))
        for route in profile.routes.sorted() { print(route) }
        exit(0)
    }
    guard args.count == 1 else { exit(64) }
    try checkProfile()
    try checkDesk()
    try checkLaunch()
    try checkLauncher()
    try checkTransactions()
    try checkNavigation()
    try checkSendFollow()
    try checkConstrainedReveal()
    try checkWorkspaceCursor()
    try checkStreamFit()
    try checkSettlement()
    try checkTimeoutRecovery()
    try checkConstrainedArrival()
    try checkSiblingFit()
    try checkKeptShape()
    try checkWindowJoin()
    try checkFreshWindows()
    try checkFloatingOrder()
    try checkUtilityPanel()
    try checkParkedSplit()
    try checkCadence()
    try checkHover()
    try checkFocusDecoration()
    try checkDepartures()
    try checkCloseFocus()
    try checkCloseLaunch()
    try checkContinuity()
    try checkHomeRecovery()
    try checkRecovery()
    try checkAbandoned()
} catch {
    if args.count == 1 { print("FAIL · \(error)") }
    exit(1)
}
