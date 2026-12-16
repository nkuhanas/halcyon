import BarChild
import CryptoKit
import Darwin
import Foundation
import NativeBar

package enum Clients {
    package static let tailscale = "/Applications/Tailscale.app"

    package static func exitNode() -> ExitState {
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
    private static let qualified = [
        "sleep-mode.sh": "d7d8e97974f34ee6971da0b272d854fb338e5d8e6536f2201302f12afe9b1ac9"
    ]

    private static func verifiedDirectory() -> URL? {
        let directory = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("code/dotfiles/arch-hyprland-dotfiles/macos/scripts")
            .resolvingSymlinksInPath()
        for (name, digest) in qualified {
            let file = directory.appendingPathComponent(name)
            var st = stat()
            guard lstat(file.path, &st) == 0, st.st_mode & S_IFMT == S_IFREG, st.st_mode & 0o022 == 0,
                  st.st_uid == getuid(), (1...65_536).contains(st.st_size), access(file.path, X_OK) == 0,
                  let data = try? Data(contentsOf: file),
                  SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == digest else { return nil }
        }
        return directory
    }

    package static var installed: Bool { verifiedDirectory() != nil }

    // Login-only reconciliation is restricted to sync. The script takes
    // the same lock as a gesture, re-reads the *current* policy and exits
    // before any credential prompt. A command result does not prove repair.
    static func reconcileDisplay(_ expected: Bool) -> Bool {
        guard let directory = verifiedDirectory(), Hardware.sleepDisabled() == expected else { return false }
        let script = directory.appendingPathComponent("sleep-mode.sh").path
        guard let response = try? BarChild.capture("/bin/bash", ["--noprofile", "--norc", script, "sync"],
                                                    timeout: 2_000_000_000, limit: 64) else { return false }
        return response == Data((expected ? "off\n" : "on\n").utf8)
    }

    // A zero exit means only that the existing helper returned. The next
    // independent report controls the badge. No optimistic paint or retry.
    package static func toggleSleep(ifDisabled expected: Bool) -> Bool {
        guard let directory = verifiedDirectory(), Hardware.sleepDisabled() == expected else { return false }
        let script = directory.appendingPathComponent("sleep-mode.sh").path
        return (try? BarChild.capture("/bin/bash", ["--noprofile", "--norc", script, "toggle"],
                                      timeout: 120_000_000_000, limit: 4096)) != nil
    }
}
