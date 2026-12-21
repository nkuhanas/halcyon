import AppKit
import HalcyonUI
import DesktopProfile
import HalcyonActivity
import PointerPolicy
import SettingsUI
import SuiteLink
import SwiftUI

@main
@MainActor
enum SettingsMain {
    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        if args == ["--help"] {
            print("Halcyon Settings\nOpen the installed app to manage your local profile.")
            return
        }
        if args == ["profile-check"] {
            guard let snapshot = ProfileSnapshot.installed else { exit(EX_CONFIG) }
            print(snapshot.revision)
            return
        }
        guard args.isEmpty || args == ["--check"] || args == ["--check-services"] else { exit(EX_USAGE) }
        do {
            let fd = try lease()
            defer { close(fd) }
            let snapshot = try ProfileSnapshot.current()
            if args == ["--check-services"] {
                // Diagnostic caller has no UI event loop and asks only for
                // status. Never request previews or print paths or app labels.
                let state = try ServiceClient.machine(.status, revision: snapshot.revision)
                let board = try ServiceClient.clipboard(.status, revision: snapshot.revision)
                guard board.recent.isEmpty else { exit(EX_PROTOCOL) }
                print("Settings · power \(state.power.state.rawValue) · clipboard \(board.mode.rawValue) · \(state.system.apps.count) login apps")
                return
            }
            let session = try Session(snapshot, checking: args == ["--check"])
            if args == ["--check"] {
                print("Settings · profile valid · \(session.model.saved.values.count) device rules")
                return
            }
            Activity.start(.settings)
            let controller = PanelController(session, floating: snapshot.profile.floats(Bundle.main.bundleIdentifier))
            let app = NSApplication.shared
            app.delegate = controller
            app.setActivationPolicy(.regular)
            withExtendedLifetime(controller) { app.run() }
        } catch {
            if args.isEmpty {
                let alert = NSAlert()
                alert.messageText = "Settings couldn’t open"
                alert.informativeText = "Finish any Halcyon update and check the installed profile, then open Settings again."
                alert.runModal()
            }
            exit(EX_UNAVAILABLE)
        }
    }

    // Share the installed release with this app's updater. A launch
    // cannot straddle replacement and maintenance never kills an editor.
    private static func lease() throws -> Int32 {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let file = home.appendingPathComponent("Library/Application Support/Halcyon/Settings/release.lock")
        let app = home.appendingPathComponent("Applications/Halcyon Settings.app")
        guard getuid() != 0, geteuid() == getuid(), Bundle.main.bundleIdentifier == "io.halcyon.settings",
              Bundle.main.bundleURL.path == app.path, app.resolvingSymlinksInPath().path == app.path,
              file.resolvingSymlinksInPath().path == file.path else { throw PointerFailure.invalid }
        let fd = open(file.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        var st = stat()
        guard fd >= 0 else { throw PointerFailure.storage }
        guard fstat(fd, &st) == 0, st.st_uid == getuid(), st.st_nlink == 1,
              st.st_mode & S_IFMT == S_IFREG, st.st_mode & 0o077 == 0, flock(fd, LOCK_SH | LOCK_NB) == 0
        else { close(fd); throw PointerFailure.busy }
        return fd
    }
}

@MainActor
private final class PanelController: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let session: Session
    private var panel: NSWindow?
    private var discard = false
    private let floating: Bool

    init(_ session: Session, floating: Bool) {
        self.session = session
        self.floating = floating
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        let item = menu.addItem(withTitle: "Halcyon Settings", action: nil, keyEquivalent: "")
        let application = NSMenu()
        application.addItem(withTitle: "Hide Halcyon Settings", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        application.addItem(withTitle: "Quit Halcyon Settings", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.submenu = application
        let window = menu.addItem(withTitle: "Window", action: nil, keyEquivalent: "")
        let actions = NSMenu(title: "Window")
        actions.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        actions.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        window.submenu = actions
        NSApp.mainMenu = menu

        let rect = CGRect(origin: .zero, size: SettingsSheet.initial)
        let panel = WorkspaceWindow(contentRect: rect, styleMask: [.titled, .closable, .resizable, .miniaturizable,
                                                             .fullSizeContentView], backing: .buffered, defer: true)
        panel.participate(initial: floating ? .floating : .tiled)
        panel.title = "Halcyon Settings"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.titlebarSeparatorStyle = .none
        panel.isReleasedWhenClosed = false
        panel.minSize = SettingsSheet.minimum
        panel.delegate = self
        panel.contentView = NSHostingView(rootView: SettingsSheet(session.model))
        panel.setContentSize(SettingsSheet.initial)
        panel.center()
        self.panel = panel
        session.start()
        panel.makeKeyAndOrderFront(nil)
        Activity.record(.info, .ready)
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        guard let panel else { return }
        session.visible(panel.occlusionState.contains(.visible))
    }

    func applicationDidBecomeActive(_ notification: Notification) { session.refresh() }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        panel?.makeKeyAndOrderFront(nil)
        return true
    }

    private func canClose() -> Bool {
        guard !session.model.saving, !session.model.keyboard.saving else { NSSound.beep(); return false }
        guard !discard, session.model.dirty || session.model.keyboard.dirty else { return true }
        let dialog = NSAlert()
        dialog.messageText = "Discard unapplied input changes?"
        dialog.informativeText = "Saved settings and appearance choices will stay in place."
        dialog.addButton(withTitle: "Keep editing")
        dialog.addButton(withTitle: "Discard changes")
        discard = dialog.runModal() == .alertSecondButtonReturn
        return discard
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { canClose() }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        canClose() ? .terminateNow : .terminateCancel
    }
    func applicationWillTerminate(_ notification: Notification) {
        session.stop()
        Activity.finish()
    }
}
