import AppKit
import CaptureMedia
import CaptureUI
import DesktopProfile
import HalcyonActivity
import HalcyonAppearance
import HalcyonUI
import MediaEditor
import UniformTypeIdentifiers

@main
@MainActor
enum MediaMain {
    static func main() {
        umask(0o077)
        let args = Array(CommandLine.arguments.dropFirst())
        if args == ["--help"] {
            print("Halcyon Media\nView and play files. Draw on or redact a picture, or trim a movie.")
            return
        }
        if args == ["profile-check"] {
            guard let profile = ProfileSnapshot.installed else { exit(EX_CONFIG) }
            print(profile.revision)
            return
        }
        guard args.isEmpty, Bundle.main.bundleIdentifier == "io.halcyon.media", getuid() != 0 else { exit(EX_USAGE) }
        let folder = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Halcyon/Media", isDirectory: true)
        // Shared with the updater, so an open editor holds back a replacement.
        guard let running = try? CaptureLock.running(in: folder) else { exit(EX_UNAVAILABLE) }
        Activity.start(.media)
        let controller = MediaController()
        let app = NSApplication.shared
        app.delegate = controller
        app.setActivationPolicy(.regular)
        withExtendedLifetime((running, controller)) { app.run() }
    }
}

@MainActor
private final class MediaController: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    private let theme: ThemeSelection
    private let floating: Bool
    private var windows: [NSWindow] = []
    private var opening = 0
    private var stepping = false

    override init() {
        let profile = ProfileSnapshot.installed?.profile
        theme = ThemeSelection(profile: profile?.id, base: profile?.theme)
        floating = profile?.floats("io.halcyon.media") == true
        super.init()
    }

    private func editor(_ window: NSWindow?) -> EditorView? { window?.contentView as? EditorView }

    func applicationWillFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        func add(_ title: String, _ items: [(String, Selector, String)]) {
            let submenu = NSMenu(title: title)
            for (name, action, key) in items { submenu.addItem(withTitle: name, action: action, keyEquivalent: key) }
            menu.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = submenu
        }
        add("Halcyon Media", [("Hide Halcyon Media", #selector(NSApplication.hide(_:)), "h"),
                              ("Quit Halcyon Media", #selector(NSApplication.terminate(_:)), "q")])
        add("File", [("Open…", #selector(choose), "o"), ("Save a Copy", #selector(saveCopy), "s"),
                     ("Close", #selector(NSWindow.performClose(_:)), "w")])
        add("Edit", [("Undo", #selector(undoMark), "z"), ("Redo", #selector(redoMark), "Z")])
        add("Window", [("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m")])
        NSApp.mainMenu = menu
        theme.observe { [weak self] next in
            guard let self else { return }
            for window in windows { editor(window)?.theme = next }
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Activity.record(.info, .ready)
        // Started without a file, from the launcher for example.
        if windows.isEmpty, opening == 0 { choose() }
    }

    /// Several files at once share one window, and the arrow keys stay among them.
    func application(_ application: NSApplication, open urls: [URL]) {
        if let first = urls.first { open(first, list: urls.count > 1 ? urls : nil) }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows visible: Bool) -> Bool {
        if windows.isEmpty, opening == 0 { choose() }
        return true
    }

    @objc private func choose() {
        opening += 1
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image, .audiovisualContent]
        panel.allowsMultipleSelection = true
        panel.message = "Choose pictures, movies or sound."
        panel.begin { [weak self] answer in
            guard let self else { return }
            opening -= 1
            if answer == .OK { application(NSApp, open: panel.urls) }
            quitIfIdle()
        }
        NSApp.activate()
    }

    private func open(_ file: URL, list: [URL]?) {
        if list == nil, let window = windows.first(where: { editor($0)?.file == file }) {
            window.makeKeyAndOrderFront(nil)
            return
        }
        opening += 1
        Task {
            defer { opening -= 1; quitIfIdle() }
            do {
                let view = try await EditorView.open(file, theme: theme.current)
                view.list = list
                show(view)
            } catch {
                Activity.record(.warning, .actionFailed, .unsupported)
                let alert = NSAlert()
                alert.messageText = "Media can’t open this file"
                alert.informativeText = "The file is damaged, or in a format macOS can’t read."
                alert.runModal()
            }
        }
    }

    private func show(_ view: EditorView, in shown: NSWindow? = nil) {
        view.onSave = { saved in
            Activity.record(.info, saved.png == nil ? .videoSaved : .imageSaved)
            let copied = saved.png.map { CaptureClipboard.image($0, to: .general) }
                ?? CaptureClipboard.file(saved.file, to: .general)
            if !copied { Activity.record(.warning, .actionFailed, .clipboard) }
            let redacted = (view as? MarkupEditor)?.markup.redacts == true
            return "Saved \(saved.file.lastPathComponent)" + (copied ? " and copied" : "")
                + (redacted ? ". The original is not redacted." : "")
        }
        view.onFailure = { Activity.record(.error, .exportFailed) }
        if let movie = view as? TrimEditor {
            movie.volume = UserDefaults.standard.object(forKey: "volume") as? Double ?? 1
            movie.onVolume = { UserDefaults.standard.set($0, forKey: "volume") }
        }
        view.onStep = { [weak self, weak view] forward in view.map { self?.step($0, forward: forward) } }
        Task {
            let list = await files(around: view)
            guard list.count > 1, let index = list.firstIndex(where: { $0.path == view.file.path }) else { return }
            view.place = "\(index + 1) of \(list.count)"
        }
        if let shown {
            editor(shown)?.close()
            shown.title = view.file.lastPathComponent
            shown.contentView = view
            shown.makeFirstResponder(view)
            view.begin()
            return
        }
        let room = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1200, height: 800)
        let size = CGSize(width: min(1080, room.width * 0.8), height: min(760, room.height * 0.8))
        let window = WorkspaceWindow(contentRect: CGRect(origin: .zero, size: size),
                                     styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                                     backing: .buffered, defer: true)
        window.participate(initial: floating ? .floating : .tiled)
        window.title = view.file.lastPathComponent
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.minSize = EditorView.minimum
        window.delegate = self
        window.contentView = view
        window.setContentSize(size)
        window.center()
        windows.append(window)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(view)
        NSApp.activate()
        view.begin()
    }

    private func files(around view: EditorView) async -> [URL] {
        if let list = view.list { return list }
        return await MediaFiles.folder(of: view.file)
    }

    private func step(_ view: EditorView, forward: Bool) {
        guard !stepping, let window = view.window, canLeave(view) else { return }
        stepping = true
        let discarding = view.dirty
        Task {
            defer { stepping = false }
            // Pass over a file that cannot be read.
            for file in MediaFiles.beyond(view.file, in: await files(around: view), forward: forward) {
                guard let next = try? await EditorView.open(file, theme: theme.current) else { continue }
                // Closed or drawn on while the next file was loading.
                guard windows.contains(window), editor(window) === view, !view.saving, discarding || !view.dirty else { return next.close() }
                next.list = view.list
                show(next, in: window)
                return
            }
            view.say(forward ? "This is the last file." : "This is the first file.")
        }
    }

    @objc private func saveCopy() { editor(NSApp.keyWindow)?.save() }
    @objc private func undoMark() { editor(NSApp.keyWindow)?.undo() }
    @objc private func redoMark() { editor(NSApp.keyWindow)?.redo() }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        item.action == #selector(saveCopy) ? editor(NSApp.keyWindow)?.dirty == true : true
    }

    private func canClose(_ window: NSWindow) -> Bool {
        guard let view = editor(window) else { return true }
        return canLeave(view)
    }

    private func canLeave(_ view: EditorView) -> Bool {
        guard !view.saving else { NSSound.beep(); return false }
        guard view.dirty else { return true }
        view.window?.makeKeyAndOrderFront(nil)
        let alert = NSAlert()
        alert.messageText = "Leave without saving?"
        alert.informativeText = "Your changes to \(view.file.lastPathComponent) are not in any file yet. The original stays."
        alert.addButton(withTitle: "Keep editing")
        alert.addButton(withTitle: "Discard changes")
        return alert.runModal() == .alertSecondButtonReturn
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { canClose(sender) }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        editor(window)?.close()
        windows.removeAll { $0 === window }
        quitIfIdle()
    }

    private func quitIfIdle() {
        guard windows.isEmpty, opening == 0 else { return }
        // Let the closing window finish first.
        DispatchQueue.main.async { NSApp.terminate(nil) }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        windows.allSatisfy(canClose) ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        theme.stop()
        Activity.finish()
    }
}
