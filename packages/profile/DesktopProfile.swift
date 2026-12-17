import CryptoKit
import Darwin
import Foundation

/// The profile selects existing capabilities. It cannot name an executable,
/// pass shell text, select a signing identity or request a permission.
package struct DesktopProfile: Codable, Equatable, Sendable {
    package enum Integration: String, Codable, Sendable { case sleepMode, loginApps, tailscale }
    package enum TerminalConfig: String, Codable, Sendable { case application, xdg }

    package let version: Int
    package let id, theme: String
    package struct Rail: Codable, Sendable, Equatable {
        package let left, right: [String]
    }
    package let bar: Rail
    package let banks: [[Int]]
    package let focusFollowsPointer: Bool
    // Omission preserves the behavior of pre-existing v1 profiles.
    package let cursorFollowsWorkspace: Bool?
    package let bindings: [String: String]
    package let applicationHomes: [String: Int]
    package let floating, preserveOnClose: [String]
    package let ghosttyConfig: TerminalConfig
    package let firefoxProfile: String?
    package let integrations: [Integration]
    package let pointers: [PointerRule]?

    package enum Issue: String, Error {
        case document, version, identifier, theme, bar, banks, rules, integrations, browser, transport, action, storage
    }

    package static func decode(_ data: Data) throws -> Self {
        guard (1...32_768).contains(data.count),
              let profile = try? JSONDecoder().decode(Self.self, from: data),
              let original = try? JSONSerialization.jsonObject(with: data) as? NSDictionary,
              let normalized = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(profile)) as? NSDictionary,
              original == normalized else { throw Issue.document }
        guard profile.version == 1 else { throw Issue.version }
        guard PointerRule.valid(profile.pointers ?? []) else { throw Issue.rules }
        guard profile.id.range(of: "^[a-z][a-z0-9-]{0,47}$", options: .regularExpression) != nil,
              profile.id.last?.isNewline != true else { throw Issue.identifier }
        guard ["poimandres-storm", "ivory", "catppuccin-mocha"].contains(profile.theme) else { throw Issue.theme }
        let numbers = profile.banks.flatMap { $0 }
        let slots = Set(numbers)
        guard profile.banks.count == 2, profile.banks.allSatisfy({ (1...10).contains($0.count) }),
              slots.count == numbers.count, slots.allSatisfy({ (1...20).contains($0) }) else { throw Issue.banks }
        let bundles = Array(profile.applicationHomes.keys) + profile.floating + profile.preserveOnClose
        guard bundles.count <= 128, bundles.allSatisfy({
            $0.count <= 180 && $0.last?.isNewline != true &&
                $0.range(of: "^[A-Za-z0-9-]+([.][A-Za-z0-9-]+)+$", options: .regularExpression) != nil
        }), Set(profile.applicationHomes.values).isSubset(of: slots),
            Set(profile.floating).count == profile.floating.count,
            Set(profile.preserveOnClose).count == profile.preserveOnClose.count else { throw Issue.rules }
        guard Set(profile.integrations).count == profile.integrations.count else { throw Issue.integrations }
        let items = profile.bar.left + profile.bar.right
        let supported = ["cpu", "memory", "gpu", "disk", "volume", "network", "vpn", "sleep", "battery", "clock"]
        guard !items.isEmpty, Set(items).isSubset(of: supported), Set(items).count == items.count,
              !items.contains("vpn") || profile.integrations.contains(.tailscale),
              !items.contains("sleep") || profile.integrations.contains(.sleepMode),
              !profile.integrations.contains(.loginApps) || profile.integrations.contains(.tailscale)
        else { throw Issue.bar }
        if let name = profile.firefoxProfile {
            guard !name.isEmpty, name.count <= 128,
                  name.allSatisfy({ $0.isLetter || $0.isNumber || " ._-".contains($0) })
            else { throw Issue.browser }
        } else if profile.bindings.values.contains("app.firefox") { throw Issue.browser }
        guard (1...Transport.names.count).contains(profile.bindings.count),
              Set(profile.bindings.keys).isSubset(of: Set(Transport.names)) else { throw Issue.transport }
        // Action vocabulary is checked by the WM at validation and registration.
        guard profile.bindings.values.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 64 }) else { throw Issue.action }
        return profile
    }

    package func home(for bundle: String?) -> Int? { bundle.flatMap { applicationHomes[$0] } }
    package func floats(_ bundle: String?) -> Bool { bundle.map(floating.contains) == true }
    package func protects(_ bundle: String?) -> Bool { bundle.map(preserveOnClose.contains) == true }

    /// Reserve only the qualified private transport. Physical key positions,
    /// device normalization and ordinary keyboard input stay outside the app.
    package enum Transport {
        package static let groups = [[0, 1], [0, 1, 3], [0, 1, 2], [0, 1, 2, 3], [0, 2], [0, 2, 3], [1, 2], [1, 2, 3]]
        package static let names: [String] = groups.flatMap { group in
            let prefix = group.map { ["ctrl", "alt", "cmd", "shift"][$0] }.joined(separator: "-")
            return (13...20).map { "\(prefix)-f\($0)" }
        }
    }
}

/// Immutable, process-local input. Load once at launch, never on a hotkey or
/// meter tick. A checked installation selects a complete version by hash.
package struct ProfileSnapshot: Sendable {
    package let profile: DesktopProfile
    package let revision: String
    package let directory: URL

    package static let installed: Self? = try? current()

    package static func current() throws -> Self {
        let base = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Halcyon/Profiles")
        return try load(base)
    }

    package static func load(_ base: URL) throws -> Self {
        let revision = String(decoding: try read(base.appendingPathComponent("active"), limit: 64), as: UTF8.self)
        guard revision.utf8.count == 64, revision.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
        else { throw DesktopProfile.Issue.storage }
        let folder = base.appendingPathComponent(revision)
        let bytes = try read(folder.appendingPathComponent("profile.json"), limit: 32_768)
        guard digest(bytes) == revision else { throw DesktopProfile.Issue.storage }
        return Self(profile: try .decode(bytes), revision: revision, directory: folder)
    }

    // Closed, version-pinned migration adapters. No profile-supplied scripts.
    package enum Helper: String, CaseIterable {
        case sleepMode = "sleep-mode.sh"
        case login = "desktop-startup.sh"
        case network = "start-tailscale.sh"

        package func pin(for profile: DesktopProfile) -> String {
            // V1 readers must still be able to validate pre-cutover snapshots.
            // Native input has its own login job. Its hook never opens another writer.
            if self == .login, profile.pointers != nil {
                return "af213c8095609e61dcd72d87928fa8c3fd47fdd6e30bad3d833bee14e8e9cd4d"
            }
            return pin
        }

        package var pin: String {
            switch self {
            case .sleepMode: "d7d8e97974f34ee6971da0b272d854fb338e5d8e6536f2201302f12afe9b1ac9"
            case .login: "190c024d9524bd639fa2670e8967f0e095aeb58b1b991eec611e4710c07fdc4e"
            case .network: "a348a7627b660560b3fe6a23a1a4d92a816aed929648a0513697d1df0a1395c7"
            }
        }
        package func enabled(in profile: DesktopProfile) -> Bool {
            profile.integrations.contains(self == .sleepMode ? .sleepMode : .loginApps)
        }
    }

    package func helper(_ role: Helper) throws -> URL {
        guard role.enabled(in: profile) else { throw DesktopProfile.Issue.integrations }
        let url = directory.appendingPathComponent(role.rawValue)
        guard access(url.path, X_OK) == 0, Self.digest(try Self.read(url, limit: 65_536)) == role.pin(for: profile)
        else { throw DesktopProfile.Issue.storage }
        return url
    }

    package static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func read(_ url: URL, limit: Int) throws -> Data {
        guard url.resolvingSymlinksInPath().path == url.path else { throw DesktopProfile.Issue.storage }
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { throw DesktopProfile.Issue.storage }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0, st.st_uid == getuid(), st.st_nlink == 1,
              st.st_mode & S_IFMT == S_IFREG, st.st_mode & 0o077 == 0,
              (1...limit).contains(Int(st.st_size)) else { throw DesktopProfile.Issue.storage }
        var bytes = [UInt8](repeating: 0, count: Int(st.st_size))
        guard Darwin.read(fd, &bytes, bytes.count) == bytes.count else { throw DesktopProfile.Issue.storage }
        return Data(bytes)
    }
}

extension ProfileSnapshot {
    // Desktop jobs need to know whether to reserve the legacy transport.
    // Installation of a keyboard map, on its own, conveys no such authority.
    package static let keyboardMarker = "keyboard.active"

    package var keyboardEnrolled: Bool {
        let location = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Halcyon/Input")
            .appendingPathComponent(Self.keyboardMarker)
        return (try? Self.read(location, limit: 64)) == Data(profile.id.utf8)
    }
}
