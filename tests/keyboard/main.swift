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

do {
    if CommandLine.arguments.count == 1 {
        try checkEngine()
        try checkClipboard()
        try checkBounds()
        try checkWire()
        try checkPreferences()
        try checkMappings()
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
