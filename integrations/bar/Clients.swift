import BarChild
import DesktopProfile
import Darwin
import Foundation
import SuiteModel

package enum Clients {
    package static let tailscale = "/Applications/Tailscale.app"
    package static let hasVPN = ProfileSnapshot.installed?.profile.integrations.contains(.tailscale) == true
    package static let hasSleep = ProfileSnapshot.installed?.profile.integrations.contains(.sleepMode) == true
    package static var installed: Bool { ProfileSnapshot.installed != nil }

    package static var client: String? {
        let path = tailscale + "/Contents/MacOS/Tailscale"
        var file = stat()
        guard hasVPN, lstat(path, &file) == 0, file.st_mode & S_IFMT == S_IFREG,
              file.st_uid == 0 || file.st_uid == getuid(), file.st_mode & 0o022 == 0,
              URL(fileURLWithPath: path).resolvingSymlinksInPath().path == path else { return nil }
        return path
    }

    package static func exitNode(expected: String? = nil) -> TunnelSample {
        guard let client else { return TunnelSample(nil) }
        let args = expected == nil ? ["status", "--json", "--peers=false"] : ["status", "--json"]
        let data = try? BarChild.capture(client, args, timeout: 1_500_000_000, limit: 2_097_152)
        return TunnelSample(data, expected: expected)
    }
}
