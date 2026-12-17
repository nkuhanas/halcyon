import AppKit
import DesktopProfile

/// Clock, Capture and Settings have no access to the Yazi command channel.
/// Requests address only the installed bundle, never a default file opener.
@MainActor
package enum FilesLink {
    private static var bundle: URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        guard DesktopTerminal.filesHost(home: home) != nil else { return nil }
        return DesktopTerminal.filesBundle(home: home)
    }

    private static var configuration: NSWorkspace.OpenConfiguration {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        config.promptsUserIfNeeded = false
        return config
    }

    /// Read the stored choice in the recipient. A delayed message cannot
    /// carry a palette from a stale profile into the current one.
    package static func refreshTheme() {
        guard let app = bundle else { return }
        let config = configuration
        config.createsNewApplicationInstance = true
        config.arguments = ["theme"]
        NSWorkspace.shared.openApplication(at: app, configuration: config, completionHandler: nil)
    }

    /// Success means delivery to Files. Only Files can verify a Yazi hover.
    package static func show(_ url: URL) async throws {
        guard url.isFileURL, let app = bundle else { throw CocoaError(.fileNoSuchFile) }
        _ = try await NSWorkspace.shared.open([url], withApplicationAt: app, configuration: configuration)
    }
}
