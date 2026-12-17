import AppKit

/// Classify only regular suite apps in the personal installation. This
/// helps identify the work layer, never a permission or signature check.
/// The WM still requires a matched AX lifetime and an opt-in action pair.
package enum WorkspaceClient {
    package static func accepts(_ app: NSRunningApplication?) -> Bool {
        guard let app, app.activationPolicy == .regular, !app.isTerminated,
              let bundle = app.bundleIdentifier, let url = app.bundleURL,
              let executable = app.executableURL else { return false }
        return matches(bundle: bundle, at: url, executable: executable,
                       home: FileManager.default.homeDirectoryForCurrentUser)
    }

    package static func matches(bundle: String, at url: URL, executable: URL, home: URL) -> Bool {
        let prefix = "io.halcyon."
        guard bundle.hasPrefix(prefix), bundle.count > prefix.count,
              url.lastPathComponent.hasPrefix("Halcyon "), url.pathExtension == "app",
              url.deletingLastPathComponent().path == home.appendingPathComponent("Applications").path else {
            return false
        }
        let name = "halcyon-" + bundle.dropFirst(prefix.count)
        return executable.path == url.appendingPathComponent("Contents/MacOS").appendingPathComponent(name).path
    }
}

/// A cooperating app owns its normal AppKit windows. The WM can ask it
/// to change stacking, never the application's activation or key window.
/// Both layers remain below AppKit's floating palettes and system surfaces.
package enum WorkspaceLayer: Int, CaseIterable, Sendable {
    case tiled = 0
    case floating = 1

    package var action: String {
        switch self {
        case .tiled: "Halcyon · Use workspace tile order"
        case .floating: "Halcyon · Keep above workspace tiles"
        }
    }
}

@MainActor
package class WorkspaceWindow: NSWindow {
    /// Explicitly opt in. Use the same checked profile as the WM before
    /// the first order-in. The WM takes over after committing a home.
    package func participate(initial: WorkspaceLayer) {
        level = Level(rawValue: initial.rawValue)
        setAccessibilityCustomActions(WorkspaceLayer.allCases.map { layer in
            NSAccessibilityCustomAction(name: layer.action) { [weak self] in
                guard let self, self.eligible else { return false }
                self.level = Level(rawValue: layer.rawValue)
                return self.level.rawValue == layer.rawValue
            }
        })
    }

    private var eligible: Bool {
        isVisible && !isMiniaturized && !NSApp.isHidden && WorkspaceLayer(rawValue: level.rawValue) != nil
            && !styleMask.contains(.fullScreen) && attachedSheet == nil && sheetParent == nil && NSApp.modalWindow == nil
    }

    package override func accessibilityPerformRaise() -> Bool {
        guard isVisible, !isMiniaturized, !NSApp.isHidden else { return false }
        guard !NSApp.isActive else { return super.accessibilityPerformRaise() }
        guard eligible else { return false }
        // Default AXRaise in a background app can report success while
        // putting its window immediately *behind* the active app.
        orderFrontRegardless()
        return true
    }
}
