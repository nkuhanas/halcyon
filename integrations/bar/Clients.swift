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

    // Only a completed local gesture can request one of these two owner
    // commands. The original workspace helper carries the shared intent token.
    // Sleep retains the original system authentication and assertion lifecycle.
    package enum Request: Sendable {
        case navigate(Int)
        case toggleSleep(disabled: Bool)

        package var arguments: [String]? {
            switch self {
            case .navigate(let n):
                guard (1...20).contains(n) else { return nil }
                return ["focus-workspace.sh", String(n)]
            case .toggleSleep:
                return ["sleep-mode.sh", "toggle"]
            }
        }
        var timeout: UInt64 {
            switch self {
            case .navigate: 5_000_000_000
            case .toggleSleep: 120_000_000_000
            }
        }
    }

    // Refuse a changed install. Never execute a script string read from the
    // old bar, a label, a peer or a workspace publication.
    private static let qualified = [
        "focus-workspace.sh": "dc16813a02b36355e4125d4e715ba5abaa30641f12a3537e19bc2467db7636dc",
        "workspace-intent.sh": "bcc3074185e8c2a2bcb9f69bf1751e7b3601f178eb5e7117edb7f06a292fd5f0",
        "aerospace-client.sh": "d7164dde20f061a359769a4115f540b94dfacfecd18f58922be920d8de0515a1",
        "sleep-mode.sh": "d7d8e97974f34ee6971da0b272d854fb338e5d8e6536f2201302f12afe9b1ac9"
    ]

    private static func verifiedDirectory() -> URL? {
        let directory = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".config/aerospace/aerospace.toml")
            .resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("scripts")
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
    package static func send(_ request: Request) -> Bool {
        guard let arguments = request.arguments, let directory = verifiedDirectory() else { return false }
        if case .toggleSleep(let disabled) = request, Hardware.sleepDisabled() != disabled { return false }
        let script = directory.appendingPathComponent(arguments[0]).path
        return (try? BarChild.capture("/bin/bash", ["--noprofile", "--norc", script, arguments[1]],
                                      timeout: request.timeout, limit: 4096)) != nil
    }
}
