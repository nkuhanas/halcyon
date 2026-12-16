import BarChild
import DesktopProfile
import Darwin
import Foundation
import NativeBar

package enum Clients {
    package static let tailscale = "/Applications/Tailscale.app"

    package static func exitNode() -> ExitState {
        guard hasVPN else { return .unknown }
        let client = tailscale + "/Contents/MacOS/Tailscale"
        var file = stat()
        guard lstat(client, &file) == 0, file.st_mode & S_IFMT == S_IFREG,
              file.st_uid == 0 || file.st_uid == getuid(), file.st_mode & 0o022 == 0,
              let data = try? BarChild.capture(client, ["status", "--json", "--peers=false"],
                                               timeout: 1_500_000_000, limit: 2_097_152)
        else { return .unknown }
        return ExitState(data)
    }

    // Sleep is the only control with a script. Navigation stays on the
    // authenticated WM stream. Recheck the exact sleep helper at use.
    package static let hasVPN = ProfileSnapshot.installed?.profile.integrations.contains(.tailscale) == true
    package static let hasSleep = ProfileSnapshot.installed?.profile.integrations.contains(.sleepMode) == true

    package static var installed: Bool {
        guard let snapshot = ProfileSnapshot.installed else { return false }
        return !hasSleep || (try? snapshot.helper(.sleepMode)) != nil
    }

    // Login-only reconciliation is restricted to sync. The script takes
    // the same lock as a gesture, re-reads the *current* policy and exits
    // before any credential prompt. A command result does not prove repair.
    static func reconcileDisplay(_ expected: Bool) -> Bool {
        guard let script = try? ProfileSnapshot.installed?.helper(.sleepMode).path,
              Hardware.sleepDisabled() == expected else { return false }
        guard let response = try? BarChild.capture("/bin/bash", ["--noprofile", "--norc", script, "sync"],
                                                    timeout: 2_000_000_000, limit: 64) else { return false }
        return response == Data((expected ? "off\n" : "on\n").utf8)
    }

    // A zero exit means only that the existing helper returned. The next
    // independent report controls the badge. No optimistic paint or retry.
    package static func toggleSleep(ifDisabled expected: Bool) -> Bool {
        guard let script = try? ProfileSnapshot.installed?.helper(.sleepMode).path,
              Hardware.sleepDisabled() == expected else { return false }
        return (try? BarChild.capture("/bin/bash", ["--noprofile", "--norc", script, "toggle"],
                                      timeout: 120_000_000_000, limit: 4096)) != nil
    }
}
