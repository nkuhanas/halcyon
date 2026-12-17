import Darwin
import Foundation
import Security

/// The private System profile contains data, never executable paths, CLI
/// arguments, credentials, or login items. Startup is separately opt-in.
package struct SystemPlan: Codable, Equatable, Sendable {
    package struct App: Codable, Sendable, Equatable {
        package let label: String
        package let bundle: String
        package let hidden: Bool
    }

    package struct Network: Codable, Sendable, Equatable {
        package let exitNode: String
        package let acceptRoutes: Bool
        package let allowLAN: Bool
    }

    package let version: Int
    package let profile: String
    package let apps: [App]
    package let network: Network?

    package static func decode(_ data: Data) throws -> Self {
        let issue = DesktopProfile.Issue.integrations
        guard data.count <= 32_768, let plan = try? JSONDecoder().decode(Self.self, from: data),
              let original = try JSONSerialization.jsonObject(with: data) as? NSDictionary,
              let normalized = try JSONSerialization.jsonObject(with: JSONEncoder().encode(plan)) as? NSDictionary,
              original == normalized, plan.version == 1,
              matches(plan.profile, "[a-z][a-z0-9-]{0,47}"),
              (1...8).contains(plan.apps.count),
              Set(plan.apps.map { $0.bundle.lowercased() }).count == plan.apps.count,
              Set(plan.apps.map { $0.label.lowercased() }).count == plan.apps.count else { throw issue }
        for app in plan.apps {
            guard app.bundle.utf8.count <= 180, matches(app.bundle, "[A-Za-z0-9-]+([.][A-Za-z0-9-]+)+"),
                  !app.bundle.lowercased().hasPrefix("io.halcyon."),
                  (1...36).contains(app.label.count), app.label.utf8.count <= 108,
                  app.label.contains(where: \.isLetter),
                  app.label.allSatisfy({ $0.isLetter || $0.isNumber || " ._+-".contains($0) })
            else { throw issue }
        }
        if let network = plan.network {
            let labels = network.exitNode.split(separator: ".", omittingEmptySubsequences: false)
            guard network.exitNode.utf8.count <= 253, labels.allSatisfy({
                matches(String($0), "[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?")
            }) else { throw issue }
        }
        return plan
    }

    private static func matches(_ value: String, _ pattern: String) -> Bool {
        value.range(of: "\\A" + pattern + "\\z", options: .regularExpression) != nil
    }

    package func validate(_ desktop: DesktopProfile) throws {
        guard desktop.id == profile, desktop.integrations.contains(.loginApps),
              network == nil || desktop.integrations.contains(.tailscale) else {
            throw DesktopProfile.Issue.integrations
        }
    }

    /// The installer suppresses startup effects during the current login.
    /// Installation is never treated as a request to launch or reconnect.
    package struct Installation: Sendable, Codable {
        package let plan: SystemPlan
        package let skipLogin: String

        package init(_ plan: SystemPlan) throws {
            self.plan = plan
            skipLogin = try Self.login()
        }

        package static func current(_ desktop: DesktopProfile) throws -> Self {
            let url = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/Halcyon/System")
                .appendingPathComponent(desktop.id + ".json")
            let bytes = try ProfileSnapshot.read(url, limit: 35_000)
            let result = try JSONDecoder().decode(Self.self, from: bytes)
            _ = try SystemPlan.decode(JSONEncoder().encode(result.plan))
            try result.plan.validate(desktop)
            guard result.skipLogin.range(of: #"\A[0-9A-Fa-f-]{36}-[0-9]{1,10}\z"#,
                                         options: .regularExpression) != nil else {
                throw DesktopProfile.Issue.storage
            }
            return result
        }

        package static func login() throws -> String {
            var session: SecuritySessionId = 0
            var flags = SessionAttributeBits()
            var buffer = [CChar](repeating: 0, count: 64)
            var count = buffer.count
            guard SessionGetInfo(callerSecuritySession, &session, &flags) == errSecSuccess,
                  session != 0, flags.contains(.sessionHasGraphicAccess), !flags.contains(.sessionIsRemote),
                  sysctlbyname("kern.bootsessionuuid", &buffer, &count, nil, 0) == 0, count == 37,
                  let boot = UUID(uuidString: String(decoding: buffer.prefix(36).map { UInt8(bitPattern: $0) },
                                                     as: UTF8.self)) else { throw DesktopProfile.Issue.storage }
            return "\(boot.uuidString)-\(session)"
        }
    }
}
