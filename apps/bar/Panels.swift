import AppKit
import HalcyonUI
import BarChild
import BarHardware
import BarMemory
import BarSession
import DesktopProfile
import NativeBar
import MachineServices
import SuiteModel
import HalcyonActivity
import HalcyonAppearance
import HalcyonEvents

@MainActor
final class Panels: NSObject, NSApplicationDelegate {
    let session: UUID
    let mode: Lease.Mode
    let painter: Painter
    let activity = BarActivity()
    private var locked = false
    let feed: Feed
    let launcher: Launcher
    let themes: ThemeSelection
    let outlines: OutlineSelection
    let clipLength: ClipSelection
    let clipMic: ClipMicSelection
    let clipMicLevel: ClipMicLevelSelection
    private var clipping: EventToken?
    private let profileRevision: String
    var surfaces: [Surface] = []
    var details: SurfacePanel?
    var memorySamples: UInt64 = 0
    var actions = Actions()
    var phase: Phase = .warming
    var epoch: UInt64 = 1
    private var input: DispatchSourceRead?
    private var timer: DispatchSourceTimer?
    private var pending = false
    private var changing = false
    private var lastValues: [Module: Value]?
    private var lastBanks: [Bank] = []
    private var lastSend: UInt64 = 0
    var drawTime = Timing()
    private var commitTime = Timing()
    private var first: UInt64 = 0
    private var activeSince: UInt64?
    private var lastVerified = 0
    private var wakePending = false

    enum Phase { case warming, ready, active, retiring }

    init(session: UUID, mode: Lease.Mode, snapshot: ProfileSnapshot) throws {
        let profile = snapshot.profile
        let left = profile.bar.left.compactMap(Module.init(rawValue:))
        let right = profile.bar.right.compactMap(Module.init(rawValue:))
        guard left.count == profile.bar.left.count, right.count == profile.bar.right.count else {
            throw SessionError.incompatible
        }
        profileRevision = snapshot.revision
        themes = ThemeSelection(profile: profile.id, base: profile.theme)
        outlines = OutlineSelection(profile: profile.id)
        clipLength = ClipSelection(profile: profile.id)
        clipMic = ClipMicSelection(profile: profile.id)
        clipMicLevel = ClipMicLevelSelection(profile: profile.id)
        painter = Painter(theme: themes.current, left: left, right: right)
        feed = Feed(modules: Set(left + right))
        launcher = Launcher(snapshot)
        self.session = session
        self.mode = mode
    }

    static func run(id: UUID, mode: Lease.Mode) throws {
        let app = NSApplication.shared
        guard app.setActivationPolicy(.accessory) else { throw SessionError.notReady }
        guard let snapshot = ProfileSnapshot.installed else { throw SessionError.incompatible }
        let delegate = try Panels(session: id, mode: mode, snapshot: snapshot)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        first = BarChild.now
        feed.owner = self
        launcher.owner = self
        feed.machine.available = { [weak self] in
            guard let self else { return false }
            return phase == .active && mode == .login && !locked && !changing && !feed.paused && lastVerified > 0
        }
        feed.machine.refresh = { [weak self] all in
            self?.feed.refresh(.sleep)
            if all {
                self?.feed.refresh(.power)
                self?.feed.refresh(.network)
                self?.feed.refresh(.exit)
            }
        }
        feed.machine.changed = { [weak self] in self?.refreshPower() }
        clipping = EventSignal(.clipStatus).observe { [weak self] in self?.feed.refresh(.clip) }
        actions.owner = self
        observeDesktop()
        themes.observe { [weak self] next in self?.applyTheme(next) }
        outlines.observe { [weak self] mode in
            (self?.details?.contentView as? BarDetails)?.refresh(outline: mode)
        }
        rebuild(initial: true)
        feed.observe()
        let source = DispatchSource.makeReadSource(fileDescriptor: STDIN_FILENO, queue: .main)
        source.setEventHandler { [weak self] in self?.receive() }
        input = source
        source.resume()
        let updates = DispatchSource.makeTimerSource(queue: .main)
        updates.schedule(deadline: .now() + 2, repeating: .seconds(2), leeway: .milliseconds(90))
        updates.setEventHandler { [weak self] in
            guard let self else { return }
            self.feed.pulse()
            self.heartbeat()
        }
        timer = updates
        updates.resume()
    }

    private func observeDesktop() {
        let lock = DistributedNotificationCenter.default()
        lock.addObserver(self, selector: #selector(didLock), name: .init("com.apple.screenIsLocked"), object: nil)
        lock.addObserver(self, selector: #selector(didUnlock), name: .init("com.apple.screenIsUnlocked"), object: nil)
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(screensChanged),
                           name: NSApplication.didChangeScreenParametersNotification, object: nil)
        center.addObserver(self, selector: #selector(clockChanged), name: .NSSystemTimeZoneDidChange, object: nil)
        center.addObserver(self, selector: #selector(clockChanged), name: .NSSystemClockDidChange, object: nil)
        let workspace = NSWorkspace.shared.notificationCenter
        for event in [NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification,
                      NSWorkspace.willSleepNotification] {
            workspace.addObserver(self, selector: #selector(suspend), name: event, object: nil)
        }
        for event in [NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification,
                      NSWorkspace.didWakeNotification] {
            workspace.addObserver(self, selector: #selector(wake), name: event, object: nil)
        }
    }

    private func geometry() -> [(NSScreen, DisplayFrame)]? {
        let screens = NSScreen.screens
        guard (1...64).contains(screens.count) else { return nil }
        var result: [(NSScreen, DisplayFrame)] = []
        var seen = Set<UInt32>()
        var ids = [CGDirectDisplayID](repeating: 0, count: 65)
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(65, &ids, &count) == .success, count == screens.count else { return nil }
        for (index, screen) in screens.enumerated() {
            let bounds = screen.frame
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32,
                  id != 0, seen.insert(id).inserted, CGDisplayIsInMirrorSet(id) == 0,
                  index > 0 || CGDisplayIsMain(id) != 0 else { return nil }
            var cutout: Cutout?
            if screen.safeAreaInsets.top > 0 {
                guard let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea else { return nil }
                cutout = Cutout(left: left.maxX - bounds.minX - 8, right: right.minX - bounds.minX + 8)
            }
            result.append((screen, DisplayFrame(id: id, bounds: bounds, scale: screen.backingScaleFactor, notch: cutout)))
        }
        guard seen == Set(ids.prefix(Int(count))) else { return nil }
        return result
    }

    @objc private func clockChanged() { feed.resetClock() }

    @objc private func didLock() {
        locked = true
        closeDetails()
        activity.stop()
    }

    @objc private func didUnlock() {
        locked = false
        if phase == .active && !changing && !feed.paused && lastVerified > 0 { activity.start(self) }
    }

    @objc private func suspend() {
        guard !feed.paused else { return }
        feed.pause()
        fence()
    }

    @objc private func wake() {
        themes.refresh()
        outlines.refresh()
        wakePending = true
        screensChanged()
    }

    private func fence() {
        epoch &+= 1
        feed.machine.invalidate()
        actions.invalidate()
        closeDetails()
        activity.stop()
        for surface in surfaces { surface.panel.ignoresMouseEvents = true }
    }

    @objc private func screensChanged() {
        guard !changing, phase != .retiring else { return }
        changing = true
        fence()
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(220)) { [weak self] in
            guard let self else { return }
            self.changing = false
            if self.feed.paused && !self.wakePending { return }
            self.wakePending = false
            self.rebuild(initial: false)
        }
    }

    private func rebuild(initial: Bool) {
        guard let displays = geometry() else { fail() }
        let old = surfaces
        surfaces = displays.map { _, display in
            guard let surface = Surface(display: display, painter: painter, owner: self) else { fail() }
            return surface
        }
        old.forEach { $0.retire() }
        lastValues = nil
        lastBanks = []
        (lastVerified, activeSince) = (0, nil)
        let ids = displays.map { $0.1.id }
        if initial { feed.reset(ids) }
        else { feed.resume(ids) }
        if phase == .active { paint(); show() }
    }

    func authorityChanged() {
        // A held press cannot cross a handoff, reconnect or workspace revision.
        guard phase == .active, !changing, !feed.paused else { return }
        epoch &+= 1
        lastBanks.removeAll()
        paint()
        // The new epoch ended a check of just-shown panels. Without one the heartbeat never starts.
        if lastVerified == 0 { confirm(epoch) }
    }

    func updated() {
        guard !changing, !feed.paused, phase != .retiring, !pending else { return }
        pending = true
        // Group results from one timer turn, bounded below one 120 Hz frame.
        // Mouse events and the stop path bypass the telemetry batch.
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(7)) { [weak self] in
            guard let self else { return }
            self.pending = false
            if self.feed.paused || self.changing || self.phase == .retiring { return }
            if self.phase == .warming {
                guard self.feed.complete else {
                    if BarChild.now - self.first > 5_000_000_000 { self.fail() }
                    return
                }
                self.paint()
                // At login the WM may not have published yet. Show the
                // meters with navigation disarmed until fresh evidence arrives.
                self.phase = .ready
                self.report(.ready)
            } else { self.paint() }
        }
    }

    private func applyTheme(_ next: DesktopTheme) {
        guard phase != .retiring, painter.theme != next else { return }
        painter.theme = next
        lastValues = nil
        launcher.apply(next)
        guard !changing, !feed.paused, !surfaces.isEmpty else { return }
        paint()
        refreshDetailsTheme()
        activity.redraw()
    }

    private func paint() {
        let start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let now = BarChild.now
        let values = feed.values(now)
        let banks = surfaces.map { feed.bank($0.display.id, now) }
        if let content = details?.contentView as? BarDetails,
           let index = surfaces.firstIndex(where: { $0.display.id == content.displayID }) {
            updateSettings(content, bank: banks[index], readings: values.values.filter(\.available).count)
        }
        guard values != lastValues || banks != lastBanks else { return }
        lastValues = values
        lastBanks = banks
        for (surface, bank) in zip(surfaces, banks) {
            guard let layout = painter.layout(surface.display, values: values, bank: bank) else { fail() }
            surface.view.update(layout, epoch: epoch)
        }
        commitTime.record(ns: clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start)
    }

    private func receive() {
        var byte: UInt8 = 0
        let n = Darwin.recv(STDIN_FILENO, &byte, 1, MSG_DONTWAIT)
        if n < 0 && (errno == EINTR || errno == EAGAIN) { return }
        if n != 1 { retire(recover: true) }
        switch Instruction(rawValue: byte) {
        case .present where phase == .ready:
            guard !changing, !feed.paused else { fail() }
            phase = .active
            show()
            feed.refresh(.sleep)
        case .quit: retire(recover: false)
        default: fail()
        }
    }

    private func show() {
        lastVerified = 0
        activeSince = BarChild.now
        surfaces.forEach { $0.present() }
        confirm(epoch)
    }

    private func confirm(_ generation: UInt64) {
        guard phase == .active, epoch == generation, !changing, !feed.paused, let activeSince,
              let top = surfaces.first?.display.bounds.maxY else { return }
        let seen = surfaces.filter { $0.confirmed(primaryTop: top) }.count
        if seen == surfaces.count && seen > 0 && (launcher.engaged || NSApp.keyWindow == nil && NSApp.mainWindow == nil) {
            lastVerified = seen
            surfaces.forEach { $0.panel.ignoresMouseEvents = false }
            report(.painted)
            if mode == .login, let profile = ProfileSnapshot.installed { feed.machine.start(profile) }
            if !locked { activity.start(self) }
        } else if BarChild.now - activeSince < 1_400_000_000 {
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(65)) { [weak self] in
                self?.confirm(generation)
            }
        } else { fail() }
    }

    /// The bar never takes focus. While the launcher is open, and briefly after, focus
    /// is the owner's choice (D56): its panel, the text system's helpers or activation.
    private var ownsFocus: Bool {
        !launcher.engaged && (NSApp.isActive || NSApp.mainWindow != nil || NSApp.keyWindow != nil)
    }

    private func report(_ kind: Signal.Kind) {
        var health = Health()
        health.panels = surfaces.count
        health.confirmed = lastVerified
        health.banks = lastBanks.filter(\.canNavigate).count
        health.freshCounts = lastBanks.filter(\.occupancyFresh).count
        let values = lastValues ?? [:]
        health.profileRevision = profileRevision
        health.unavailable = Module.allCases.filter { feed.modules.contains($0) && values[$0]?.available != true }.map(\.rawValue)
        health.updates = feed.updates
        health.workspaceSamples = feed.workspaceSamples
        health.nativeWM = feed.nativeSource
        health.memorySamples = memorySamples
        health.theme = painter.theme.name
        health.activityFeed = activity.inbox.connection.rawValue
        health.activityBatches = activity.inbox.batches
        health.alertsMuted = activity.inbox.muted
        if mode == .login {
            health.displayGuard = Clients.hasSleep ? feed.awake.state.rawValue : "unmanaged"
            health.policyChecks = feed.awake.checks
            health.repairAttempts = feed.awake.attempts
        }
        health.ownsFocus = ownsFocus
        if health.ownsFocus { Activity.record(.warning, .controlFailed, .focus) }
        health.draws = drawTime.count
        health.p95DrawUS = drawTime.p95US
        health.worstDrawUS = drawTime.worstUS
        health.commits = commitTime.count
        health.p95CommitUS = commitTime.p95US
        health.worstCommitUS = commitTime.worstUS
        health.controlFailures = actions.failures
        health.sleeping = feed.paused || changing
        let usage = Usage.sample()
        health.processCPUUS = usage.cpu
        health.footprintBytes = usage.footprint
        health.rssBytes = usage.rss
        health.idleWakeups = usage.idleWakeups
        health.interruptWakeups = usage.interrupts
        health.childCPUUS = usage.childCPU
        do { try Channel.report(Signal(kind, health)) }
        catch { retire(recover: true) }
        lastSend = BarChild.now
    }

    private func heartbeat() {
        guard phase == .active, lastVerified > 0, BarChild.now - lastSend > 900_000_000 else { return }
        if !changing && !feed.paused && surfaces.contains(where: { !$0.panel.isVisible || $0.panel.frame != $0.display.rail }) {
            fail()
        }
        report(.painted)
    }

    func dispatch(_ target: Destination, kind: GestureKind, from view: RailView, epoch: UInt64) {
        guard phase == .active, self.epoch == epoch, !feed.paused, !changing,
              let source = surfaces.first(where: { $0.view === view }), !source.panel.ignoresMouseEvents else { return }
        if case .sleep = target, case .secondary = kind, mode == .login, !locked {
            togglePower(source)
            return
        }
        if target == .clip {
            if case .wheel = kind { return }
            if !locked { toggleClip(source) }
            return
        }
        if target == .memory {
            if case .primary = kind { toggleMemory(source) }
            return
        }
        if target == .about {
            guard !locked else { return }
            switch kind {
            case .primary: toggleDetails(source)
            case .secondary: toggleActivity(source)
            case .wheel: break
            }
            return
        }
        closeDetails()
        if case .workspace(let number) = target {
            let now = BarChild.now
            let bank = feed.bank(source.display.id, now)
            guard case .primary = kind, bank.canNavigate,
                  bank.slots.contains(where: { $0.number == number }) else { return }
            feed.select(number, on: source.display.id, now: now)
            return
        }
        actions.perform(target, kind: kind)
    }

    func applicationWillTerminate(_ notification: Notification) {
        if phase != .retiring { try? Channel.report(Signal(.leave)) }
    }

    func fail() -> Never {
        try? Channel.report(Signal(.failed))
        retire(recover: true)
    }

    @objc func requestStop() {
        fence()
        try? Channel.report(Signal(.leave))
        retire(recover: true)
    }

    private func retire(recover: Bool) -> Never {
        phase = .retiring
        themes.stop()
        outlines.stop()
        fence()
        timer?.cancel()
        input?.cancel()
        surfaces.forEach { $0.retire() }
        feed.stop()
        // A normal stop is owned by the supervisor. On loss of that process
        // the same recovery record lets this side clear only its own lease.
        if recover {
            try? Supervisor.recover(session, files: SessionFiles.local())
        }
        exit(0)
    }
}
