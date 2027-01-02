import DesktopProfile
import Foundation
import KeyboardPolicy

func require(_ condition: @autoclosure () -> Bool, _ description: String) {
    if !condition() {
        FileHandle.standardError.write(Data(("FAIL · " + description + "\n").utf8))
        exit(1)
    }
}

func inspect(describe: Bool = true) throws -> KeyPlan {
    let limit = KeyboardMap.byteLimit + 32_768
    let input = FileHandle.standardInput.readData(ofLength: limit + 1)
    guard input.count <= limit,
          let envelope = try JSONSerialization.jsonObject(with: input) as? [String: Any],
          envelope.count == 2, let keyboard = envelope["keyboard"] as? [String: Any],
          let desktop = envelope["profile"] as? [String: Any] else { throw KeyIssue.document }
    // Preserve unknown fields until the production validators can reject them.
    guard let profile = try? DesktopProfile.decode(JSONSerialization.data(withJSONObject: desktop))
    else { throw KeyIssue.profile }
    let map = try KeyboardMap.decode(JSONSerialization.data(withJSONObject: keyboard))
    let plan = try KeyPlan(map, routes: profile.routes)
    if describe {
        print("Checked \(map.positions) positions in \(map.rules.count) rules, \(plan.routes.count) desktop actions.")
    }
    return plan
}

func checkLaptopScreen() {
    let second: UInt64 = 1_000_000_000
    var screen = LaptopScreen()
    require(screen.press(laptop: true, others: 0, at: 0) == nil && !screen.off, "never the only display")
    require(screen.press(laptop: true, others: 2, at: 0) == .turnOff && screen.off, "chord turns it off")
    require(screen.observe(laptop: false, others: 2, at: second) == .none, "it stays off")
    // Opening the lid may turn it on again.
    require(screen.observe(laptop: true, others: 2, at: 60 * second) == .turnOff, "lid opened")
    require(screen.observe(laptop: false, others: 0, at: 70 * second) == .lookAgain, "displays may be waking")
    require(screen.observe(laptop: false, others: 2, at: 73 * second) == .none && screen.off, "displays woke")
    require(screen.observe(laptop: false, others: 0, at: 80 * second) == .lookAgain, "the wait starts over")
    require(screen.observe(laptop: false, others: 0, at: 87 * second) == .turnOn && !screen.off, "last display unplugged")
    require(screen.press(laptop: false, others: 1, at: 100 * second) == LaptopScreen.Step.none && screen.off, "chord with the lid closed")
    for _ in 0..<3 { require(screen.observe(laptop: true, others: 1, at: 101 * second) == .turnOff, "tried again") }
    require(screen.observe(laptop: true, others: 1, at: 102 * second) == .giveUp && !screen.off, "no loop")
    _ = screen.press(laptop: true, others: 1, at: 200 * second)
    require(screen.press(laptop: false, others: 1, at: 201 * second) == .turnOn && !screen.off, "chord turns it on")
}

do {
    if CommandLine.arguments.count == 1 {
        try checkEngine()
        try checkSystemChords()
        try checkSentModifiers()
        try checkSharedLayer()
        try checkClipboard()
        try checkBounds()
        try checkWire()
        try checkPreferences()
        try checkMappings()
        checkLaptopScreen()
        checkQuartz()
    } else if CommandLine.arguments.dropFirst() == ["benchmark"] {
        try benchmark(compiled(), target: key("7"))
    } else if CommandLine.arguments.dropFirst() == ["benchmark-map"] {
        // Same synthetic schedule, evaluated on a caller-supplied map.
        // Nothing reads a local profile automatically or dispatches an action.
        try benchmark(inspect(describe: false), target: key("7"))
    } else if CommandLine.arguments.dropFirst() == ["check"] {
        _ = try inspect()
    } else { exit(64) }
} catch {
    print("Invalid keyboard map · \((error as? KeyIssue)?.rawValue ?? "document")")
    exit(65)
}
