import HalcyonActivity
import AppKit
import FilesLink
import CaptureMedia
import CaptureUI
import DesktopProfile
import HalcyonAppearance
import HalcyonUI
import HalcyonEvents

@MainActor
final class CaptureController: NSObject, NSApplicationDelegate {
    enum Phase { case menu, permission, selecting, preparing, starting, recording, stopping, exporting, receipt, done }
    private let surfaceChanged = EventSignal(.captureSurface)

    private let scope = ViewScope()
    let folder: URL
    let initial: CaptureKind?
    private let clip: Bool
    let theme: ThemeSelection
    let island: IslandWindow
    var phase: Phase = .menu
    var gate: CaptureGate?
    private var panelLease: CaptureLock?
    var cut: DesktopCut?
    var picker: Picker?
    var job: Task<Void, Never>?
    var deadline: Task<Void, Never>?
    var recorder: Recorder?
    var elapsedTimer: Timer?
    var expanded = false
    var stopReason: String?
    var saved: SavedCapture?
    private var handingOff = false
    var hidden = false

    init(folder: URL, initial: CaptureKind?, gate: CaptureGate?, clip: Bool = false) {
        self.folder = folder
        self.clip = clip
        self.initial = initial
        self.gate = gate
        let profile = ProfileSnapshot.installed?.profile
        theme = ThemeSelection(profile: profile?.id, base: profile?.theme)
        island = IslandWindow(theme: theme.current)
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        theme.observe { [weak self] choice in
            self?.island.repaint(choice)
            self?.picker?.theme = choice
        }
        scope.onClose { [theme] in theme.stop() }
        island.action = { [weak self] in self?.click($0) }
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.willSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            workspace.addObserver(self, selector: #selector(suspended), name: name, object: nil)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(displaysChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        let signals = DistributedNotificationCenter.default()
        signals.addObserver(self, selector: #selector(suspended), name: .init("com.apple.screenIsLocked"), object: nil)
        let watch = surfaceChanged.observe { [weak self] in self?.yieldReceiptToNewCapture() }
        scope.onClose { watch?.cancel() }
        scope.onClose { [weak self] in
            guard let self else { return }
            self.island.action = nil
            NSWorkspace.shared.notificationCenter.removeObserver(self)
            NotificationCenter.default.removeObserver(self)
            DistributedNotificationCenter.default().removeObserver(self)
        }
        Activity.record(.info, .ready)
        if let initial { begin(initial) }
        else if clip {
            guard claimPanel() else { return }
            surfaceChanged.publish()
            saveClip()
        }
        else if CGPreflightScreenCaptureAccess() {
            guard claimPanel() else { return }
            island.present(.launch)
        }
        else { permission() }
    }

    func applicationWillTerminate(_ notification: Notification) { scope.close() }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        switch phase {
        case .starting, .recording, .stopping, .exporting:
            hidden = true
            island.hide()
            stop()
            return .terminateCancel
        default: return .terminateNow
        }
    }

    @objc private func displaysChanged() {
        island.resetAnchor()
        guard let cut, (try? DesktopCut()) != cut else { return }
        Activity.record(.warning, .topologyChanged)
        if phase == .selecting || phase == .preparing {
            message(.topology, "Display changed", "Please select the area again.")
        } else if phase == .recording || phase == .starting {
            stopReason = "Display changed"
            stop()
        }
    }

    @objc private func suspended() {
        hidden = true
        island.hide()
        switch phase {
        case .starting, .recording, .stopping:
            Activity.record(.warning, .interrupted, .suspended)
            stop()
        case .exporting: break
        default: quit()
        }
    }

    private func claimPanel() -> Bool {
        if panelLease != nil { return true }
        do {
            panelLease = try CaptureLock.panel(in: folder)
            return true
        } catch {
            if error as? CaptureIssue != .busy { Activity.record(.error, .failed, .storage) }
            quit()
            return false
        }
    }

    private func yieldReceiptToNewCapture() {
        // A delayed self-signal, a forged hint or an older drag session cannot
        // dismiss this result. No hint can authorize acquisition or a stop.
        guard phase == .receipt, !island.held,
              let birth = NSRunningApplication.current.launchDate,
              NSRunningApplication.runningApplications(withBundleIdentifier: "io.halcyon.capture").contains(where: {
                  $0.processIdentifier != getpid() && !$0.isTerminated && ($0.launchDate ?? birth) > birth
              }) else { return }
        quit()
    }

    func begin(_ kind: CaptureKind) {
        guard phase == .menu else { return }
        do {
            if gate == nil {
                switch try CaptureGate.enter(kind, in: folder) {
                case .acquired(let held): gate = held
                case .stopSent, .idle: quit(); return
                case .busy: throw CaptureIssue.busy
                }
            }
            guard CGPreflightScreenCaptureAccess() else { permission(); return }
            let desktop = try DesktopCut()
            cut = desktop
            panelLease = nil
            island.hide()
            surfaceChanged.publish()
            if kind.records { gate?.watch { [weak self] in self?.stop() } }
            if kind == .full {
                let surface = try Surface.under(NSEvent.mouseLocation, in: desktop.screens)
                let plan = try surface.plan(kind, surface.bounds)
                prepare(.init(screen: surface, plan: plan, window: nil, audio: false), kind, desktop)
            } else {
                phase = .selecting
                let selector = Picker(cut: desktop, kind: kind, theme: theme.current)
                picker = selector
                selector.show { [weak self] choice in
                    guard let self, self.phase == .selecting else { return }
                    self.picker = nil
                    guard let choice else { Activity.record(.info, .selectionCancelled); self.quit(); return }
                    self.prepare(choice, kind, desktop)
                }
                after(180) { [weak self] in
                    Activity.record(.warning, .selectionCancelled, .timeout)
                    self?.quit()
                }
            }
        } catch CaptureIssue.busy {
            message(.busy, "Capture already active", "Finish the current capture before starting another.")
        } catch { message(.unavailable, "Display unavailable", "Use an active, extended display and try again.") }
    }

    private func prepare(_ area: RequestedArea, _ kind: CaptureKind, _ desktop: DesktopCut) {
        phase = .preparing
        after(16) { [weak self] in self?.message(.timeout, "Capture timed out", "No new image was copied.") }
        if kind.records {
            island.present(.working("Preparing \(kind.label)…"), screen: area.screen)
        }
        let home = FileManager.default.homeDirectoryForCurrentUser
        let time = Date()
        job = Task { [weak self] in
            guard let self else { return }
            do {
                let source = try await Source(area: area, cut: desktop, kind: kind)
                guard self.phase == .preparing else { return }
                if kind.records {
                    let files = try await Self.files(home, kind, time)
                    guard self.phase == .preparing, !Task.isCancelled else { files.cleanup(); return }
                    do {
                        guard try DesktopCut() == desktop else { throw CaptureIssue.changed }
                        try self.record(source, area, kind, files)
                    } catch {
                        files.cleanup()
                        throw error
                    }
                } else {
                    let image = try await source.screenshot()
                    guard self.phase == .preparing, try DesktopCut() == desktop, area.window?.current != false else {
                        throw CaptureIssue.changed
                    }
                    let files = try await Self.files(home, kind, time)
                    guard self.phase == .preparing else { files.cleanup(); return }
                    let result = try await SavedCapture.save(image, to: files)
                    guard self.phase == .preparing, !self.hidden else { return }
                    self.succeed(result, on: area.screen)
                }
            } catch {
                guard self.phase == .preparing || self.phase == .starting else { return }
                if !CGPreflightScreenCaptureAccess() { self.permission() }
                else if error as? CaptureIssue == .changed {
                    self.message(.changed, "Selection changed", "Select the window or display again.")
                } else if error as? CaptureIssue == .storage {
                    self.message(.storage, "Couldn’t save", "Check folder permissions and available space.")
                } else { self.message(.unknown, "Capture unavailable", "Check the selected area and Screen Recording access.") }
            }
        }
    }

    @concurrent
    static func files(_ home: URL, _ kind: CaptureKind, _ time: Date, clip: Bool = false) async throws -> CaptureFiles {
        do {
            let files = try CaptureFiles(home: home, kind: kind, at: time, clip: clip)
            guard !kind.records || files.spaceAvailable() else { files.cleanup(); throw CaptureIssue.storage }
            return files
        } catch { throw CaptureIssue.storage }
    }

    private func permission() {
        guard claimPanel() else { return }
        Activity.record(.warning, .accessNeeded, .screenRecording)
        phase = .permission
        release()
        island.present(.permission(requested: false))
        after(120) { [weak self] in self?.quit() }
    }

    private func click(_ action: CardAction) {
        switch action {
        case .start(let kind): begin(kind)
        case .allow where phase == .permission:
            // No launch path invokes a permission prompt. Discard the old intent.
            if CGRequestScreenCaptureAccess() || CGPreflightScreenCaptureAccess() {
                Activity.record(.info, .accessGranted, .screenRecording)
                message(nil, "Access granted", "Try your capture shortcut again.")
            } else { island.present(.permission(requested: true)) }
        case .settings where phase == .permission:
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                NSWorkspace.shared.open(url)
            }
            quit()
        case .close where phase == .menu || phase == .permission || phase == .receipt: quit()
        case .stop: stop()
        case .details where phase == .recording:
            expanded.toggle()
            elapsedTimer?.fire()
        case .reveal where phase == .receipt:
            handOff("Files unavailable · capture saved") { try await FilesLink.show($0) }
        case .edit where phase == .receipt:
            handOff("Media unavailable · capture saved") { file in
                let app = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications/Halcyon Media.app")
                _ = try await NSWorkspace.shared.open([file], withApplicationAt: app, configuration: .init())
            }
        case .copyPath, .markdown, .copyPNG, .open:
            guard phase == .receipt, let saved else { return }
            var result: Bool
            switch action {
            case .open: result = NSWorkspace.shared.open(saved.file)
            case .copyPNG: result = saved.png.map { CaptureClipboard.image($0, to: .general) } == true
            case .markdown: result = CaptureClipboard.text(saved.markdown, to: .general)
            default: result = CaptureClipboard.text(saved.file.path, to: .general)
            }
            if !result { Activity.record(.warning, .actionFailed, action == .open ? .unavailable : .clipboard) }
            if action == .open && result { quit(); return }
            let title = result ? (action == .copyPNG ? "Image copied" : action == .markdown ? "Markdown copied" : "Path copied")
                               : "Action failed · file already saved"
            presentSaved(saved, title, screen: nil)
        default: break
        }
    }

    /// The card goes away once another Halcyon app has the file.
    private func handOff(_ failure: String, _ send: @escaping @MainActor (URL) async throws -> Void) {
        guard let saved, !handingOff else { return }
        handingOff = true
        Task { [weak self] in
            do {
                try await send(saved.file)
                if self?.phase == .receipt, self?.saved?.file == saved.file { self?.quit() }
            } catch {
                guard let self, phase == .receipt, self.saved?.file == saved.file else { return }
                handingOff = false
                Activity.record(.warning, .actionFailed, .unavailable)
                presentSaved(saved, failure, screen: nil)
            }
        }
    }

    func succeed(_ saved: SavedCapture, on screen: Surface?) {
        if saved.fallback { Activity.record(.warning, .exportFailed, .encoder) }
        Activity.record(.info, saved.png != nil ? .imageSaved : saved.info.format == "gif" ? .gifSaved : .videoSaved)
        guard !hidden else { quit(); return }
        let title: String
        if let png = saved.png {
            let copied = CaptureClipboard.image(png, to: .general)
            if !copied { Activity.record(.warning, .actionFailed, .clipboard) }
            title = copied ? "Screenshot saved and copied" : "PNG saved · copy failed"
        } else if clip { title = "Clip saved" }
        else if saved.fallback { title = "GIF failed · kept MP4" }
        else if let stopReason { title = "\(saved.info.format.uppercased()) saved · \(stopReason)" }
        else { title = "\(saved.info.format.uppercased()) saved" }
        phase = .receipt
        panelLease = nil
        release()
        self.saved = saved
        presentSaved(saved, title, screen: screen)
    }

    private func presentSaved(_ item: SavedCapture, _ title: String, screen: Surface?) {
        let note = item.png == nil ? String(format: "  ·  %.1fs", item.info.seconds) : ""
        let description = item.info.pixels.description + note + "  ·  Drag to attach"
        island.present(.saved(title: title, detail: description, preview: item.thumbnail, format: item.info.format),
                       screen: screen, saved: item)
        // Clipping hides this card once it exists.
        surfaceChanged.publish()
        dismissAfterReading()
    }

    func message(_ issue: Cause?, _ title: String, _ detail: String) {
        if let issue { Activity.record(issue == .busy ? .warning : .error, .failed, issue) }
        guard !hidden else { quit(); return }
        phase = .receipt
        panelLease = nil
        release()
        island.present(.message(title: title, detail: detail))
        dismissAfterReading()
    }

    private func dismissAfterReading(_ seconds: Int = 7, left: Int = 60) {
        after(seconds) { [weak self] in
            guard let self else { return }
            if self.island.held && left > 0 { self.dismissAfterReading(1, left: left - 1) }
            else { self.quit() }
        }
    }

    func after(_ seconds: Int, _ operation: @escaping @MainActor () -> Void) {
        deadline?.cancel()
        deadline = Task {
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            operation()
        }
    }

    private func release() {
        picker?.finish()
        picker = nil
        gate?.close()
        gate = nil
        elapsedTimer?.invalidate()
        elapsedTimer = nil
        deadline?.cancel()
        job?.cancel()
        cut = nil
    }

    func quit() {
        phase = .done
        release()
        island.hide()
        scope.close()
        NSApp.terminate(nil)
    }
}
