import Darwin
import DesktopProfile
import Foundation
import OwnerDesktop

// No path, credential, bind, launch or activation surface. The installer
// validates the very same bytes that it will publish, over standard input.
private struct Summary: Encodable {
    let shortcuts: Int
}

do {
    let args = Array(CommandLine.arguments.dropFirst())
    guard args.isEmpty || args == ["system"] || args == ["stage-system"] else { exit(64) }
    let data = FileHandle.standardInput.readData(ofLength: 32_769)
    if !args.isEmpty {
        let plan = try SystemPlan.decode(data)
        if args == ["stage-system"] {
            try plan.validate(ProfileSnapshot.current().profile)
            let installed = try SystemPlan.Installation(plan)
            FileHandle.standardOutput.write(try JSONEncoder().encode(installed))
        }
        exit(0)
    }
    let profile = try DesktopProfile.decode(data)
    let slots = Set(profile.banks.joined())
    for value in profile.bindings.values {
        guard Command.named(value, slots: slots) != nil else { throw DesktopProfile.Issue.action }
    }
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    let result = Summary(shortcuts: profile.bindings.count)
    FileHandle.standardOutput.write(try encoder.encode(result))
} catch {
    let reason = (error as? DesktopProfile.Issue)?.rawValue ?? "document"
    FileHandle.standardError.write(Data("Invalid profile · \(reason)\n".utf8))
    exit(65)
}
