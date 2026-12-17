import Foundation
import KeyboardPolicy

/// Explicitly supplied, synthetic physical combinations from the independent
/// migration checker. No user profile or installed application discovery.
func compare() throws {
    struct Profile: Decodable { let keyboard: KeyboardMap; let routes: [String] }
    struct Test: Decodable {
        let key: PhysicalKey
        let flags: UInt16
        let layers: [Layer]
        let bundle, executable: String?
        let ordinal: Int?
    }
    guard let line = readLine() else { throw KeyIssue.document }
    let decoder = JSONDecoder()
    let profile = try decoder.decode(Profile.self, from: Data(line.utf8))
    let plan = try KeyPlan(profile.keyboard, routes: Set(profile.routes))
    var total = 0
    var matches = Set<Int>()
    while let line = readLine() {
        let test = try decoder.decode(Test.self, from: Data(line.utf8))
        let app = plan.match(bundle: test.bundle, homeRelativePath: test.executable)
        let index = plan.resolveIndex(test.key, flags: KeyFlags(rawValue: test.flags), layers: test.layers, app: app)
        total += 1
        guard index == test.ordinal else {
            print("Mismatch in generated example \(total), expected group \(test.ordinal ?? -1), got \(index ?? -1)")
            throw KeyIssue.binding
        }
        if let index { matches.insert(index) }
    }
    require(total > 0, "no supplied cases")
    print("PASS · Swift precedence matches \(total) generated examples · \(matches.count) winning rule groups")
}
