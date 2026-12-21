import AppKit
import BarSession
import OwnerDesktop

extension Executor {
    /// Titles for the named windows only, read through Accessibility within a
    /// fixed budget so a hung app cannot hold the placement lane. Never logged.
    func launcherTitles(_ ids: Set<UInt64>) -> [LauncherTitles.Item] {
        guard let windows = port?.windows else { return [] }
        let deadline = Clock.now + 250 * Clock.ms
        var items: [LauncherTitles.Item] = []
        for (id, window) in windows where ids.contains(id.alias) {
            guard Clock.now < deadline else { break }
            guard AXUIElementSetMessagingTimeout(window.element, 0.05) == .success,
                  let title = NativeWindow.value(window.element, kAXTitleAttribute) as? String, !title.isEmpty
            else { continue }
            items.append(.init(id: id.alias, title: String(title.prefix(200))))
        }
        return items
    }
}

/// What the WM accepts from the launcher, beyond the snapshot check.
package enum LauncherPolicy {
    // Halcyon's own residents are never launched by hand.
    private static let refused: Set = ["io.halcyon.wm", "io.halcyon.bar", "io.halcyon.input"]
    private static let routed: [String: Destination] = [
        "com.mitchellh.ghostty": .ghostty, "io.halcyon.files": .yazi,
        "md.obsidian": .obsidian, "org.mozilla.firefox": .firefox,
    ]

    /// A profile route keeps its own arguments, such as the terminal config or browser profile.
    package static func launch(_ bundle: String, routes: Set<String>) -> Command? {
        guard bundle.count <= 255, !refused.contains(bundle),
              (try? /[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+/.wholeMatch(in: bundle)) != nil else { return nil }
        if let destination = routed[bundle], routes.contains(Command.launch(destination).route) {
            return .launch(destination)
        }
        return .open(bundle)
    }

    /// An existing absolute directory, for a new terminal there. Nothing is typed or run.
    package static func terminal(_ directory: String, routes: Set<String>) -> Command? {
        var isDirectory: ObjCBool = false
        guard routes.contains("app.ghostty"), directory.hasPrefix("/"), directory.utf8.count <= 1024,
              !directory.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              FileManager.default.fileExists(atPath: directory, isDirectory: &isDirectory), isDirectory.boolValue
        else { return nil }
        return .terminal(directory)
    }

    package static func action(_ route: String, routes: Set<String>, slots: Set<Int>) -> Command? {
        guard routes.contains(route), let command = Command.named(route, slots: slots) else { return nil }
        switch command {
        case .solo, .fullscreen, .float, .close, .workspace, .launch(.halcyon): return command
        default: return nil
        }
    }
}
