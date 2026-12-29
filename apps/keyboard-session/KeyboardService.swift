import AppKit
import Carbon
import DesktopProfile
import ClipboardServices
import SuiteModel
import HalcyonActivity
import HalcyonEvents
import KeyboardLink
import KeyboardPolicy
import PointerPolicy

private struct Configuration: Sendable {
    let profile: ProfileSnapshot
    let preferences: KeyboardPreferences
    let plan: KeyPlan
    let stream: StreamOwner?
    var revision: String { preferences.base + preferences.revision }

    init?() throws {
        let snapshot = try ProfileSnapshot.current()
        guard snapshot.keyboardEnrolled else { return nil }
        profile = snapshot
        guard let selected = try PointerStore.installed.keyboard(snapshot.profile.id,
            routes: snapshot.profile.routes) else { throw KeyIssue.profile }
        preferences = selected
        stream = try? PointerStore.installed.streamOwner()
        plan = try KeyPlan(selected.current, routes: selected.routes)
    }
}

/// A satellite of the existing per-login Input owner. The main loop owns
/// pressed state. Configuration, hardware I/O, code validation, utilities
/// and persistence stay off the event tap.
@MainActor package final class KeyboardService: NSObject {
    private let sender: ((CGEvent) -> UInt64?)?
    private let lane = DispatchQueue(label: "io.halcyon.input.keys", qos: .userInitiated)
    private let store = PointerStore.installed
    private let wm = KeyboardClient()
    private var latencies = AdmissionWindow()
    private let utilities = KeyboardUtilities()
    private var guardian: KeyGuardian?
    private var filter: KeyFilter?
    private var current: Configuration?
    private var state = KeyboardReport(profile: "", revision: "", mode: .inactive)
    private var observations: [EventToken] = []
    private var pending: DispatchWorkItem?
    private var publication: DispatchWorkItem?
    private var readInFlight = false
    private var dirty = false
    private var active = false
    private var alive = false
    private var bypassed = false
    private var generation: UInt64 = 0
    private var retries = 0
    private var front: pid_t = 0
    private var launcherOpen = false
    private var owner: StreamOwner?
    private var ownerExit: DispatchSourceProcess?
    private let picker = Picker()
    package var pickerResult: ((ServiceResult) -> Void)?
    private var changes: UInt64 = 0
    private let passwords = PasswordChords()
    private var passwordTimer: DispatchSourceTimer?
    private struct PasswordView: Equatable {
        let device: KeyDevice?, app: ApplicationMatch, revision: String, stream, remote: Bool
    }
    private var passwordView: PasswordView?

    package init(sender: ((CGEvent) -> UInt64?)?) {
        self.sender = sender
        super.init()
    }

    package func start() {
        alive = true
        active = true
        wm.changed = { [weak self] in self?.publish() }
        wm.admissionElapsed = { [weak self] elapsed in self?.latencies.add(nanoseconds: elapsed) }
        utilities.failed = { [weak self] in
            guard let self else { return }
            state.utilityFailures &+= 1
            Activity.record(.warning, .controlFailed, .unavailable)
            publish()
        }
        utilities.screen.report = { [weak self] in
            self?.state.laptopScreen = $0
            self?.publish()
        }
        picker.report = { [weak self] in self?.pickerResult?($0) }
        picker.expired = { [weak self] in self?.filter?.arm(false) }
        passwords.action = { [weak self] action in
            self?.state.passwordUses &+= 1
            self?.perform(action)
            self?.publish()
        }
        // macOS sends no notice when a password field takes or leaves the keyboard.
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now(), repeating: .milliseconds(200), leeway: .milliseconds(50))
        timer.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.watchPasswords() } }
        passwordTimer = timer
        timer.resume()
        for topic in [EventSignal.Topic.keyPreferences, .pointerPreferences, .inputOwnership] {
            if let item = EventSignal(topic).observe({ [weak self] in
                guard let self else { return }
                switch topic {
                case .inputOwnership: syncStream()
                default:
                    if topic == .keyPreferences { bypassed = false }
                    retries = 0
                    refresh()
                }
            }) { observations.append(item) }
        }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(application(_:)),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)
        refresh()
    }

    package func stop() {
        alive = false
        active = false
        passwordTimer?.cancel()
        passwordTimer = nil
        observations.forEach { $0.cancel() }
        observations.removeAll()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        tearDown(.inactive)
        publication?.cancel()
        publication = nil
    }

    package func attachment(active: Bool) {
        guard alive else { return }
        if !active {
            self.active = false
            tearDown(.suspended)
            return
        }
        self.active = true
        retries = 0
        refresh(after: 140)
    }

    private func watchPasswords() {
        var view: PasswordView?
        if state.mode == .ready, let filter, let current, IsSecureEventInputEnabled() {
            view = PasswordView(device: filter.device, app: filter.app, revision: current.revision,
                                stream: filter.engine.streaming, remote: filter.engine.remote)
        }
        guard view != passwordView else { return }
        passwordView = view
        passwords.set(view.flatMap { filter?.engine.systemChords(device: $0.device, app: $0.app) } ?? [:])
        state.passwordEntry = view != nil
        state.passwordChords = passwords.count
        publish()
    }

    @objc private func application(_ event: Notification) {
        let app = event.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        // Opening the launcher never activates an app, so any activation means it closed.
        launcherOpen = false
        if filter != nil { match(app ?? NSWorkspace.shared.frontmostApplication) }
    }

    /// The bar's launcher takes keys without becoming frontmost (D56). Match rules as for
    /// the bar while it is open, so chords edit its query the way they edit any text field.
    package func launcher(open: Bool) {
        launcherOpen = open
        if filter != nil { match(NSWorkspace.shared.frontmostApplication) }
    }

    private func match(_ app: NSRunningApplication?) {
        front = app?.processIdentifier ?? 0
        let prefix = NSHomeDirectory() + "/"
        let path = app?.executableURL?.path
        let relative = path?.hasPrefix(prefix) == true ? path.map { String($0.dropFirst(prefix.count)) } : nil
        let match = launcherOpen ? current?.plan.match(bundle: "io.halcyon.bar") ?? .other
            : current?.plan.match(bundle: app?.bundleIdentifier, homeRelativePath: relative) ?? .other
        filter?.app = match
        picker.follow(front: front, eligible: current?.plan.permitsPicker(match) == true)
    }

    private func refresh(after milliseconds: Int = 20) {
        guard alive, active, !bypassed else { return }
        if readInFlight { dirty = true; return }
        guard pending == nil else { return }
        let task = DispatchWorkItem { [weak self] in
            guard let self else { return }
            pending = nil
            load()
        }
        pending = task
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(milliseconds), execute: task)
    }

    private func load() {
        guard alive, active, !bypassed else { return }
        let ticket = generation
        readInFlight = true
        lane.async {
            let result = Result { try Configuration() }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                readInFlight = false
                if dirty { dirty = false; refresh(); return }
                guard alive, active, !bypassed, generation == ticket else { return }
                switch result {
                case .failure: tearDown(.invalid)
                case .success(nil): tearDown(.inactive)
                case .success(.some(let value)): configure(value)
                }
            }
        }
    }

    private func configure(_ value: Configuration) {
        guard AXIsProcessTrusted() else { tearDown(.access); return }
        guard let sender else { tearDown(.unavailable); return }
        if let current, current.profile.revision == value.profile.revision, let filter, let guardian {
            if current.revision != value.revision {
                guard filter.engine.heldCount == 0 else { refresh(after: 180); return }
                filter.changePlan(value.plan)
                self.current = value
                state = KeyboardReport(profile: value.profile.revision, revision: value.revision, mode: .preparing)
                match(NSWorkspace.shared.frontmostApplication)
            }
            guardian.refresh()
            return
        }
        if guardian != nil {
            tearDown(.preparing)
            refresh(after: 200)
            return
        }
        let filter = KeyFilter(value.plan, sender: sender)
        filter.action = { [weak self] action in self?.perform(action) }
        filter.filePaste = { [weak self] in self?.picker.consume() == true }
        filter.disarmed = { [weak self] in self?.picker.cancel() }
        filter.stopRequested = { [weak self] emergency in self?.interrupt(emergency) }
        guard filter.install() else { filter.stop(); tearDown(.access); return }
        self.filter = filter
        current = value
        // Restore the correct side before the guardian makes this keyboard
        // eligible. A later refresh reconciles any concurrent launcher change.
        updateStream(value.stream)
        match(NSWorkspace.shared.frontmostApplication)
        let guardian = KeyGuardian()
        self.guardian = guardian
        controller(guardian)
        state = KeyboardReport(profile: value.profile.revision, revision: value.revision, mode: .preparing)
        publish()
        wm.start(profile: value.profile.revision)
        do { try guardian.start() } catch { interrupt(false) }
    }

    private func controller(_ guardian: KeyGuardian) {
        guardian.reply = { [weak self, weak guardian] reply in
            guard let self, self.guardian === guardian, let filter else { return }
            switch reply.state {
            case .ready, .waiting:
                retries = 0
                filter.configure(reply.services)
                state.mode = reply.state
                state.devices = reply.services.count
                state.external = reply.services.filter { !$0.integrated }.count
                syncStream()
                publish()
            case .interrupted: interrupt(false)
            default: tearDown(reply.state)
            }
        }
    }

    private func tearDown(_ mode: KeyboardReport.Mode) {
        generation &+= 1
        pending?.cancel()
        pending = nil
        dirty = false
        filter?.stop()
        filter = nil
        watchPasswords()
        guardian?.stop()
        guardian = nil
        ownerExit?.cancel()
        ownerExit = nil
        owner = nil
        picker.cancel()
        current = nil
        wm.stop()
        latencies = AdmissionWindow()
        utilities.cancel()
        if mode == .bypass || mode == .inactive { utilities.screen.release() }
        if mode != state.mode && [.mapping, .invalid, .access, .unavailable, .interrupted, .unrecognized].contains(mode) {
            Activity.record(.warning, .requestHeld, mode == .access ? .access : .unavailable)
        }
        state.mode = mode
        state.devices = 0
        state.external = 0
        publish()
    }

    private func interrupt(_ emergency: Bool) {
        state.interrupted &+= 1
        if emergency {
            let prefs = current?.preferences
            bypassed = true
            tearDown(.bypass)
            if let prefs {
                lane.async { [store] in
                    do { try store.enrollKeyboard(prefs.profile, routes: prefs.routes, enabled: false) }
                    catch { Activity.record(.error, .failed, .storage) }
                }
            }
            return
        }
        tearDown(.interrupted)
        retries += 1
        if retries <= 2 { refresh(after: retries * 500) }
    }
}

extension KeyboardService {
    private func perform(_ action: KeyAction) {
        guard alive, active, state.mode == .ready else { return }
        let stamp = KeyChannel.now
        switch action {
        case .desktop(let route):
            wm.send(route, foreground: front, now: stamp)
        case .stream(let remote):
            guard var owner else { return }
            owner.remote = remote
            self.owner = owner
            changes &+= 1
            lane.async { [store, owner] in
                do {
                    try store.stream(owner, active: true, switching: true)
                    try StreamHUD.write(remote: remote)
                } catch { Activity.record(.warning, .controlFailed, .storage) }
            }
            publish()
        case .utility, .capture:
            utilities.request(action, front: front, stamp: stamp)
        }
    }

    package func selection(_ ticket: FileTicket?) {
        picker.stage(ticket)
        filter?.arm(ticket != nil)
        if let filter, let current {
            picker.follow(front: front, eligible: current.plan.permitsPicker(filter.app))
        }
    }

    private func syncStream() {
        guard filter != nil else { return }
        changes &+= 1
        let stamp = generation, change = changes
        lane.async { [store] in
            let value = try? store.streamOwner()
            DispatchQueue.main.async { [weak self] in
                guard let self, generation == stamp, changes == change else { return }
                updateStream(value)
            }
        }
    }

    private func updateStream(_ value: StreamOwner?) {
        guard value != owner else { return }
        ownerExit?.cancel()
        ownerExit = nil
        owner = value
        filter?.stream(active: value != nil, remote: value?.remote ?? false)
        if let value {
            let event = DispatchSource.makeProcessSource(identifier: value.pid, eventMask: .exit, queue: .main)
            event.setEventHandler { [weak self] in self?.syncStream() }
            ownerExit = event
            event.resume()
            if !value.live { updateStream(nil); return }
        }
        publish()
    }

    /// Aggregate, coalesced state. No positions, applications, selections,
    /// text, clipboard payloads or per-event log.
    private func publish() {
        guard alive, publication == nil else { return }
        let task = DispatchWorkItem { [weak self] in
            guard let self else { return }
            publication = nil
            state.connected = wm.ready
            state.pending = wm.pending
            state.admission = latencies.summary
            state.admitted = wm.admitted
            state.refused = wm.refused
            state.uncertain = wm.unknown
            state.stream = filter?.engine.streaming == true
            state.streamTicket = owner?.ticket
            state.remote = filter?.engine.remote == true
            lane.async { [state, store] in
                do {
                    try store.publishKeyboard(state)
                    EventSignal(.keyStatus).publish()
                } catch { Activity.record(.error, .failed, .storage) }
            }
        }
        publication = task
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(125), execute: task)
    }
}

// Compatibility with the existing standalone stream HUD. No command launch,
// pointer grab or keyboard mode is inferred from this write-only indicator.
private enum StreamHUD {
    static func write(remote: Bool) throws {
        let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/dev-vm/input-owner")
        guard file.resolvingSymlinksInPath().path == file.path else { throw KeyIssue.profile }
        try Data((remote ? "remote\n" : "local\n").utf8).write(to: file, options: .atomic)
    }
}
