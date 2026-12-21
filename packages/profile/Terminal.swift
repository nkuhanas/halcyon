import Foundation

/// Chords and folder requests launch Ghostty with the same terminal policy.
package enum DesktopTerminal {
    package static let ghostty = URL(fileURLWithPath: "/Applications/Ghostty.app", isDirectory: true)
    package static let yazi = "/opt/homebrew/bin/yazi"
    package static let filesID = "io.halcyon.files"

    package static func filesBundle(home: URL) -> URL {
        home.appendingPathComponent("Applications/Halcyon Files.app", isDirectory: true)
    }

    package static func filesHost(home: URL) -> URL? {
        let app = filesBundle(home: home)
        let tool = app.appendingPathComponent("Contents/MacOS/halcyon-files")
        guard FileManager.default.isExecutableFile(atPath: tool.path),
              Bundle(url: app)?.bundleIdentifier == filesID,
              Bundle(url: app)?.executableURL?.standardizedFileURL == tool.standardizedFileURL
        else { return nil }
        return tool
    }

    package static func arguments(_ choice: DesktopProfile.TerminalConfig, home: URL) -> [String]? {
        guard choice == .xdg else { return [] }
        let file = home.appendingPathComponent(".config/ghostty/config.ghostty").resolvingSymlinksInPath()
        guard FileManager.default.isReadableFile(atPath: file.path) else { return nil }
        return ["--config-default-files=false", "--config-file=" + file.path]
    }

    /// The `hal` screen in a window of its own, without a title bar. nil until Halcyon's operations commands are installed.
    package static func halcyon(home: URL) -> [String]? {
        let tool = home.appendingPathComponent(".local/bin/hal").path
        guard FileManager.default.isExecutableFile(atPath: tool) else { return nil }
        return ["--macos-titlebar-style=hidden", "--window-padding-x=6", "--window-padding-y=6", "-e", tool]
    }

    package static func browseHome(home: URL, host: URL?) -> [String] {
        if let host { return ["-e", host.path, "host", "home"] }
        return ["-e", yazi, home.path]
    }
}
