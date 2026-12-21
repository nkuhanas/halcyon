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
    package let applicationHomes: [String: Int]
    package let floating, preserveOnClose: [String]
    package let ghosttyConfig: TerminalConfig
    package let firefoxProfile: String?
    package let integrations: [Integration]
    package let pointers: [PointerRule]?

    package enum Issue: String, Error {
        case document, version, identifier, theme, bar, banks, rules, integrations, browser, storage
    }

    private struct Version: Decodable { let version: Int }

    package static func decode(_ data: Data) throws -> Self {
        guard (1...32_768).contains(data.count),
              let declared = try? JSONDecoder().decode(Version.self, from: data) else { throw Issue.document }
        // Version 1 named actions by their retired F13–F20 chords.
        guard declared.version == 2 else { throw Issue.version }
        guard let profile = try? JSONDecoder().decode(Self.self, from: data),
              let original = try? JSONSerialization.jsonObject(with: data) as? NSDictionary,
              let normalized = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(profile)) as? NSDictionary,
              original == normalized else { throw Issue.document }
        guard PointerRule.valid(profile.pointers ?? []) else { throw Issue.rules }
        guard profile.id.range(of: "^[a-z][a-z0-9-]{0,47}$", options: .regularExpression) != nil,
              profile.id.last?.isNewline != true else { throw Issue.identifier }
        guard ["poimandres-storm", "ivory", "catppuccin-mocha"].contains(profile.theme) else { throw Issue.theme }
        let numbers = profile.banks.flatMap { $0 }
        let slots = Set(numbers)
        guard (2...3).contains(profile.banks.count), profile.banks.allSatisfy({ (1...10).contains($0.count) }),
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
        let supported = ["cpu", "memory", "gpu", "disk", "volume", "network", "vpn", "clip", "sleep", "battery", "clock"]
        guard !items.isEmpty, Set(items).isSubset(of: supported), Set(items).count == items.count,
              !items.contains("vpn") || profile.integrations.contains(.tailscale),
              !items.contains("sleep") || profile.integrations.contains(.sleepMode)
        else { throw Issue.bar }
        if let name = profile.firefoxProfile {
            guard !name.isEmpty, name.count <= 128,
                  name.allSatisfy({ $0.isLetter || $0.isNumber || " ._-".contains($0) })
            else { throw Issue.browser }
        }
        return profile
    }

    /// Every WM action this desktop accepts. Only the keyboard map binds keys
    /// to them. The WM checks it knows each one.
    package var routes: Set<String> {
        var result: Set<String> = ["window.solo", "window.fullscreen", "window.float", "window.close",
                                   "app.ghostty", "app.yazi", "app.halcyon", "app.obsidian", "launcher.search", "launcher.windows"]
        for side in ["left", "down", "up", "right"] {
            result.formUnion(["focus.\(side)", "move.\(side)", "nudge.\(side)"])
        }
        if firefoxProfile != nil { result.insert("app.firefox") }
        for slot in banks.joined() { result.formUnion(["workspace.\(slot)", "send.\(slot)"]) }
        return result
    }

    package func home(for bundle: String?) -> Int? { bundle.flatMap { applicationHomes[$0] } }
    package func floats(_ bundle: String?) -> Bool { bundle.map(floating.contains) == true }
    package func protects(_ bundle: String?) -> Bool { bundle.map(preserveOnClose.contains) == true }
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

    package static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func read(_ url: URL, limit: Int) throws -> Data {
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
    // Only an enrolled profile's Input may send WM actions. Installing a
    // keyboard map, on its own, conveys no such authority.
    package static let keyboardMarker = "keyboard.active"

    package var keyboardEnrolled: Bool {
        let location = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Halcyon/Input")
            .appendingPathComponent(Self.keyboardMarker)
        return (try? Self.read(location, limit: 64)) == Data(profile.id.utf8)
    }
}
