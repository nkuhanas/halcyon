import Darwin
import DesktopProfile
import Foundation
import OwnerDesktop

// No path, credential, bind, launch or activation surface. The installer
// validates the very same bytes that it will publish, over standard input.
private struct Summary: Encodable {
    let shortcuts: Int
    let hooks: [String: String]
}

do {
    guard CommandLine.arguments.count == 1 else { exit(64) }
    let data = FileHandle.standardInput.readData(ofLength: 32_769)
    let profile = try DesktopProfile.decode(data)
    let slots = Set(profile.banks.joined())
    for value in profile.bindings.values {
        guard Command.named(value, slots: slots) != nil else { throw DesktopProfile.Issue.action }
    }
    let enabled = ProfileSnapshot.Helper.allCases.filter { $0.enabled(in: profile) }
    let hooks = Dictionary(uniqueKeysWithValues: enabled.map { ($0.rawValue, $0.pin(for: profile)) })
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    let result = Summary(shortcuts: profile.bindings.count, hooks: hooks)
    FileHandle.standardOutput.write(try encoder.encode(result))
} catch {
    let reason = (error as? DesktopProfile.Issue)?.rawValue ?? "document"
    FileHandle.standardError.write(Data("Invalid profile · \(reason)\n".utf8))
    exit(65)
}
