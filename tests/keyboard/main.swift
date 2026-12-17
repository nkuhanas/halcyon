import Foundation
import KeyboardPolicy

func require(_ condition: @autoclosure () -> Bool, _ description: String) {
    if !condition() {
        FileHandle.standardError.write(Data(("FAIL · " + description + "\n").utf8))
        exit(1)
    }
}

func inspect() throws -> KeyPlan {
    let input = FileHandle.standardInput.readData(ofLength: KeyboardMap.byteLimit + 32_768)
    struct Profile: Decodable { let keyboard: KeyboardMap; let routes: [String] }
    let profile = try JSONDecoder().decode(Profile.self, from: input)
    let map = try KeyboardMap.decode(JSONEncoder().encode(profile.keyboard))
    let plan = try KeyPlan(map, routes: Set(profile.routes))
    print("Checked \(map.positions) positions in \(map.rules.count) rules, \(plan.routes.count) desktop actions.")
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
    } else if CommandLine.arguments.dropFirst() == ["check"] {
        _ = try inspect()
    } else if CommandLine.arguments.dropFirst() == ["compare"] {
        try compare()
    } else { exit(64) }
} catch {
    print("Invalid keyboard map · \((error as? KeyIssue)?.rawValue ?? "document")")
    exit(65)
}
