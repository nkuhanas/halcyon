import AppKit
import DesktopProfile
import BarSession
import DesktopCore
import OwnerDesktop
import WindowPlanner

@MainActor
final class Controller {
    private let executor: Executor
    private let parent: Lifetime
    private let order: Commission
    private let topology: DisplayCut
    private let fences = Fences()
    private var heartbeat: UInt64 = 0
    private var sampled: UInt64 = 0
    private var rest = SessionRest()
    private var started: UInt64?
    private var schedule = ObservationSchedule()
    private var applications = ApplicationProbe()
    private var wake: Timer?
    private var scheduledAt: UInt64?
    private var notices: Task<Void, Never>?
    private var lastPointer: PointerSample?
    private let followsPointer = ProfileSnapshot.installed?.profile.focusFollowsPointer == true
    private let followsWorkspace = ProfileSnapshot.installed?.profile.cursorFollowsWorkspace == true
    // Only the most recent explicit, local workspace selection can move
    // the pointer. Real motion or a button transition withdraws it.
    private var cursorIntent: UInt64?
    private var hover = HoverState()
    private var motionMonitor: Any?
    private var timer: Timer?
    private var active = false
    private var observedStream = false
    private var closing = false
    private var requests: OwnerInbox { fences.inbox }
    private var navigatingTo: Int?
    private var railState: RailState? {
        didSet {
            guard let w = railState?.selection?.alias, focusOrder.first != w else { return }
            focusOrder.removeAll { $0 == w }
            focusOrder.insert(w, at: 0)
            if focusOrder.count > 256 { focusOrder.removeLast() }
        }
    }
    /// Window numbers, most recently focused first. Memory only.
    private var focusOrder: [UInt64] = []
    private var launcher: (snapshot: LauncherSnapshot, at: UInt64, focus: ManagedWindow?)?
    private var launcherRevision: UInt64 = 0
    private var streaming = false
    private var rail: RailServer?
    private var keyboard: KeyboardServer?
    private let snapshot: ProfileSnapshot
    private let landing = Landing()
    private var decoration: FocusDecoration?

    init() throws {
        let peer = try Lifetime(getppid())
        guard try peer.executable() == Lifetime(getpid()).executable(),
              case .prepare(let order) = try Wire.next(until: Clock.now + 2 * Clock.second)
        else { throw TrialError.channel }
        guard let snapshot = ProfileSnapshot.installed, order.profileRevision == snapshot.revision
        else { throw TrialError.incompatible }
        self.snapshot = snapshot
        self.order = order
        parent = peer
        topology = try DisplayCut(session: SessionID(UUID().uuidString))
        executor = Executor(order, parent, topology, fences)
    }

    func run() async {
        do {
            try WindowSession.eligible(resuming: true)
            try await executor.prepare()
            try await executor.waitForRelease()
            guard !closing else { return }
            try await executor.check()
            // Recheck eligibility and the complete AppKit/Quartz cut in
            // this fresh process. No old screen list crosses the lease.
            try WindowSession.eligible(resuming: true)
            try topology.confirmCurrent()
            keyboard = try KeyboardServer(snapshot) { [weak self] command in self?.input(command) ?? false }
            observeChanges()
            let state = try await executor.start()
            guard !closing else { return }
            try topology.confirmCurrent()
            if let state {
                try attachRail(state)
            }
            railState = state
            lastPointer = topology.pointer()
            try Wire.report(.active)
            active = true
            if let profile = ProfileSnapshot.installed?.profile {
                decoration = FocusDecoration(profile) { [weak self] in self?.changed() }
            }
            // A movement hint brings forward a hit test. No key events,
            // interception or stored paths. The heartbeat also detects
            // movement over our own windows and missing notifications.
            motionMonitor = NSEvent.addGlobalMonitorForEvents(matching: [
                .mouseMoved, .leftMouseDragged, .leftMouseDown, .rightMouseDown, .otherMouseDown,
                .leftMouseUp, .rightMouseUp, .otherMouseUp
            ]) { [weak self] event in
                MainActor.assumeIsolated {
                    guard let self, self.active, !self.closing, !self.rest.suspended, !self.streaming else { return }
                    if self.cursorIntent != nil &&
                        (event.type != .mouseMoved || event.deltaX != 0 || event.deltaY != 0) {
                        self.cursorIntent = nil
                    }
                    if event.type == .mouseMoved {
                        guard self.followsPointer, !self.hover.needsSample else { return }
                        self.hover.moved(at: Clock.now)
                        self.armWake()
                    } else if event.type == .leftMouseDragged {
                        // A selection drag need not move the window. Sample
                        // actual geometry at a bounded rate until it changes.
                        if self.decoration?.checkDrag(at: Clock.now) == true { self.changed() }
                    } else {
                        self.resetHover()
                        // macOS may lift the pressed window over a decoration.
                        // Inspect on down as well as up. Never raise the app.
                        let released = NSEvent.pressedMouseButtons == 0
                        if self.decoration?.displayed == true ||
                            (released && (self.railState?.hasFloatLayer == true || self.decoration?.enabled == true)) {
                            self.changed()
                        }
                    }
                }
            }
            notices = Task { [weak self, events = fences.invalidations.stream] in
                for await _ in events { self?.changed() }
            }
            heartbeat = Clock.now
            timer = Timer(timeInterval: 0.10, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            if let timer { RunLoop.main.add(timer, forMode: .common) }
            // The previous worker stopped halfway through its own move, and no passive census can plan from that.
            // Select the same workspace again, as the owner's key would. Leave the pointer alone.
            if order.finish == true, let state, ForegroundGuard.current == .local {
                _ = input(.workspace(state.selected))
                cursorIntent = nil
            }
        } catch { await fail(error) }
    }

    private func attachRail(_ state: RailState) throws {
        let rail = try RailServer(topology, select: { [weak self] slot in self?.input(.workspace(slot)) },
                                  launcher: { [weak self] request in self?.launcherRequest(request) })
        self.rail = rail
        rail.update(state)
    }

    private func observeChanges() {
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(stop), name: NSWorkspace.activeSpaceDidChangeNotification,
                           object: nil)
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            center.addObserver(self, selector: #selector(suspendSession), name: name, object: nil)
        }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.sessionDidBecomeActiveNotification] {
            center.addObserver(self, selector: #selector(resumeSession), name: name, object: nil)
        }
        center.addObserver(self, selector: #selector(activated), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        center.addObserver(self, selector: #selector(launched(_:)), name: NSWorkspace.didLaunchApplicationNotification,
                           object: nil)
        for name in [NSWorkspace.didTerminateApplicationNotification, NSWorkspace.didHideApplicationNotification,
                     NSWorkspace.didUnhideApplicationNotification] {
            center.addObserver(self, selector: #selector(changed), name: name, object: nil)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(topologyChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    private func foreground() -> ForegroundGuard? {
        guard !rest.suspended else { return nil }
        let role = ForegroundGuard.current
        if role == .locked { suspendSession(); return nil }
        if role == .stream { observedStream = true }
        if streaming != (role == .stream) {
            streaming = role == .stream
            fences.inventoryEpoch.wrappingAdd(1, ordering: .acquiringAndReleasing)
            cursorIntent = nil
            decoration?.clear()
            resetHover()
            schedule.request(Clock.now)
        }
        return role
    }

    @objc private func launched(_ note: Notification) {
        if active, !closing, !rest.suspended, !streaming,
           let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
           app.activationPolicy == .regular {
            applications.launched(at: Clock.now)
        }
        changed()
    }

    @objc private func activated() {
        if rest.suspended && ForegroundGuard.current != .locked { resumeSession() }
        guard !closing, let role = foreground() else { return }
        // Invalidate old pointer samples and launch attention in both
        // directions. The stream takes precedence over the empty-slot receiver.
        resetHover()
        decoration?.clear()
        if role == .stream { landing.hide() }
        // The WM's own receiver taking over an empty workspace is not a change
        // of attention. A chord pressed just before it must still count.
        if !(landing.presented && NSApp.isActive) {
            _ = fences.generation.wrappingAdd(1, ordering: .acquiringAndReleasing)
        }
        changed()
    }
    @objc private func changed() {
        guard active, !closing, !rest.suspended else { return }
        if started != nil { decoration?.invalidate() }
        schedule.request(Clock.now)
        armWake()
    }

    // One coalescing one-shot for urgent work. Never speed up the idle
    // heartbeat. An in-progress scan or owner request rearms on completion.
    private func armWake() {
        guard !closing, active, !rest.suspended, started == nil, !requests.ready,
              let deadline = [schedule.expedited, requests.waiting ? nil : hover.deadline].compactMap({ $0 }).min(),
              deadline != scheduledAt else { return }
        wake?.invalidate()
        scheduledAt = deadline
        let now = Clock.now
        let delay = deadline > now ? Double(deadline - now) / 1e9 : 0
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.wake = nil
                self.scheduledAt = nil
                self.tick()
                self.armWake()
            }
        }
        wake = timer
        RunLoop.main.add(timer, forMode: .common)
    }
    @objc private func suspendSession() {
        guard active else { finish(.topology, hard: true); return }
        guard !closing else { return }
        rest.sleep()
        applications = ApplicationProbe()
        fences.inventoryEpoch.wrappingAdd(1, ordering: .acquiringAndReleasing)
        cursorIntent = nil
        decoration?.clear()
        fences.suspended.store(true, ordering: .releasing)
        requests.clear()
        _ = fences.generation.wrappingAdd(1, ordering: .acquiringAndReleasing)
        resetHover()
        wake?.invalidate()
        wake = nil
        scheduledAt = nil
        rail?.stop()
        rail = nil
        landing.hide()
    }

    @objc private func resumeSession() {
        rest.wake(Clock.now)
    }

    private func resumeIfSafe(_ now: UInt64) {
        guard rest.ready(now), started == nil, let state = railState,
              CGDisplayIsAsleep(CGMainDisplayID()) == 0,
              ForegroundGuard.current != .locked,
              let info = CGSessionCopyCurrentDictionary() as? [String: Any],
              info[kCGSessionOnConsoleKey as String] as? Bool == true,
              info["CGSSessionScreenIsLocked"] as? Bool != true else { return }
        do {
            try topology.confirmCurrent()
            try attachRail(state)
            lastPointer = topology.pointer()
            fences.suspended.store(false, ordering: .releasing)
            rest.resumed()
            decoration?.wake()
            schedule.request(now)
        } catch { finish(.topology, hard: true) }
    }

    @objc private func stop() {
        if !rest.suspended { finish(.topology, hard: true) }
    }
    @objc private func topologyChanged() {
        if !rest.suspended && (try? topology.confirmCurrent()) == nil { stop() }
    }

    @discardableResult
    private func input(_ command: Command, chosen: FocusStamp? = nil) -> Bool {
        guard !closing, active, !rest.suspended else { return false }
        guard let role = foreground(), role.allows(command) else { return false }
        if case .launcher(let windows) = command { return openLauncher(windows ? .windows : .search) }
        let focus = chosen ?? FocusStamp(railState?.selection, activation: fences.generation.load(ordering: .acquiring))
        // A quick launch chord can follow an in-flight selection before
        // its page reaches the bar. Only the matching committed home can
        // receive that launch. No other command inherits this hint.
        let home: Int? = switch command {
        case .launch: navigatingTo ?? railState?.selected
        default: railState?.selected
        }
        let pointer = topology.pointer()
        guard requests.offer(command, at: Clock.now, pointer: pointer, focus: focus, home: home,
                             revision: railState?.revision, foreground: role) else {
            NSSound.beep()
            return false
        }
        rebaseHover(on: pointer)
        cursorIntent = nil
        if let slot = command.navigation {
            if followsWorkspace && role == .local && NSEvent.pressedMouseButtons == 0 {
                cursorIntent = requests.intent
            }
            if slot != railState?.selected {
                decoration?.clear()
            } else if started != nil {
                // A census that predates this key is no longer current.
                // Discard its answer without hiding a still-valid border.
                decoration?.invalidate()
                schedule.request(Clock.now)
            }
        } else {
            decoration?.clear()
        }
        pump()
        return true
    }

    /// Built on this thread from the last published state, so the panel never waits for the placement lane.
    private func openLauncher(_ mode: LauncherMode) -> Bool {
        guard let rail, let state = railState else { return false }
        launcherRevision &+= 1
        var apps: [pid_t: (bundle: String, name: String)] = [:]
        let windows = state.windows.compactMap { w -> LauncherWindow? in
            if apps[w.pid] == nil, let app = NSRunningApplication(processIdentifier: w.pid), let bundle = app.bundleIdentifier {
                apps[w.pid] = (bundle, app.localizedName ?? bundle)
            }
            guard let app = apps[w.pid] else { return nil }
            return LauncherWindow(id: w.id, bundle: app.bundle, app: app.name, slot: w.slot,
                                  rank: focusOrder.firstIndex(of: w.id) ?? focusOrder.count)
        }
        let focused = state.selection.flatMap { s in state.windows.first { $0.id == s.alias } }
        let snapshot = LauncherSnapshot(mode: mode, revision: launcherRevision, windows: windows, floating: focused?.floating)
        guard rail.launcher(snapshot) else { return false }
        launcher = (snapshot, Clock.now, state.selection)
        if mode == .windows { sendTitles(Set(windows.map(\.id)), revision: snapshot.revision) }
        return true
    }

    private func sendTitles(_ ids: Set<UInt64>, revision: UInt64) {
        Task {
            let items = await executor.launcherTitles(ids)
            guard launcher?.snapshot.revision == revision else { return }
            rail?.titles(LauncherTitles(revision: revision, items: items))
        }
    }

    /// Only requests against the latest snapshot, within ten minutes, for a
    /// window it listed or a route the profile grants.
    private func launcherRequest(_ request: LauncherRequest) {
        guard let (snapshot, at, focus) = launcher, request.revision == snapshot.revision,
              Clock.now - at < 600 * Clock.second else { return }
        let routes = self.snapshot.profile.routes
        let command: Command?
        switch request {
        case .titles(_, let ids):
            let wanted = Set(ids.prefix(256)).intersection(snapshot.windows.map(\.id))
            if !wanted.isEmpty { sendTitles(wanted, revision: snapshot.revision) }
            return
        case .window(_, let id):
            // Its workspace now: it may have moved since the snapshot. A closed window is gone.
            guard snapshot.windows.contains(where: { $0.id == id }) else { return }
            command = railState?.windows.first { $0.id == id }.map { .window($0.slot, id) }
        case .launch(_, let bundle):
            command = LauncherPolicy.launch(bundle, routes: routes)
        case .terminal(_, let directory):
            command = LauncherPolicy.terminal(directory, routes: routes)
        case .action(_, let route):
            command = LauncherPolicy.action(route, routes: routes, slots: Set(self.snapshot.profile.banks.joined()))
        }
        guard let command else { return }
        launcher = nil
        input(command, chosen: FocusStamp(focus, activation: fences.generation.load(ordering: .acquiring), chosen: true))
    }

    private func pump() {
        guard !closing, active, !rest.suspended, started == nil, let sample = requests.take() else { return }
        started = Clock.now
        navigatingTo = sample.destination
        Task {
            do {
                let (response, transfer) = try await executor.dispatch(sample, cursor: cursorIntent == sample.sequence)
                var movement: WorkspaceCursor.Result?
                if let transfer, active, !closing, !rest.suspended, !streaming, !Wire.stopped,
                   !fences.revoked.load(ordering: .acquiring), !fences.cancelled.load(ordering: .acquiring) {
                    movement = transfer.commit(latest: requests.intent, allowed: cursorIntent, topology: topology)
                    // Rebase hover on the observed landing. The transfer
                    // itself must never cause a second focus change.
                    if movement != .withheld { resetHover() }
                }
                if cursorIntent == sample.sequence { cursorIntent = nil }
                switch response {
                case .unchanged:
                    requests.finish(sample, verified: false, unchanged: true, cursor: movement)
                case .applied(let reply):
                    requests.finish(sample, verified: reply.navigationVerified, cursor: movement)
                    accept(reply, sequence: sample.sequence, source: sample)
                    if decoration?.enabled == true { schedule.request(Clock.now) }
                }
            } catch {
                if error is WindowTransition {
                    requests.waitForObservation(sample, now: Clock.now)
                } else { requests.finish(sample, verified: false) }
                if cursorIntent == sample.sequence, !requests.awaitingNavigation(sample.sequence) {
                    cursorIntent = nil
                }
                await fail(error)
            }
            navigatingTo = nil
            started = nil
            pump()
            armWake()
        }
    }

    private func accept(_ reply: Feedback?, sequence: UInt64, source: Sample? = nil,
                        publication: OwnerInbox.Publication = .normal) {
        guard publication != .suppress, !closing, !rest.suspended, requests.current(sequence), let reply else { return }
        railState = reply.rail
        rail?.update(reply.rail)
        if reply.rail.hasFloatLayer { schedule.request(Clock.now + 10 * Clock.ms) }
        guard sequence == fences.inbox.intent || reply.navigationVerified else { return }
        if let n = reply.land {
            guard publication == .normal else { return }
            if let display = reply.landingDisplay {
                guard topology.pointer()?.display == display, NSEvent.pressedMouseButtons == 0 else { return }
            }
            // A late response cannot pull attention away from a stream.
            guard let role = foreground() else { return }
            if role == .stream {
                guard let source, case .workspace(n) = source.command,
                      source.focus.activation == fences.generation.load(ordering: .acquiring) else { return }
            }
            guard let shown = reply.rail.shown.first(where: { $0.value == n })?.key,
                  let screen = topology.screens.first(where: { UInt32($0.panel.number) == shown }) else { return }
            landing.show(n, on: screen, primaryHeight: topology.screens[0].bounds.height) { [executor] way in
                Task { await executor.received(n, way) }
            }
        } else if reply.rail.occupied.contains(reply.rail.selected) {
            landing.hide()
        }
    }

    private func resetHover() { rebaseHover(on: topology.pointer()) }

    private func rebaseHover(on pointer: PointerSample?) {
        hover.reset()
        lastPointer = pointer
        fences.pointer.wrappingAdd(1, ordering: .acquiringAndReleasing)
    }

    private func follow(_ entry: Hover) {
        started = Clock.now
        let sequence = fences.inbox.intent
        let pointer = fences.pointer.load(ordering: .acquiring)
        Task {
            do {
                let (reply, after) = try await executor.follow(entry, sequence: sequence, pointer: pointer)
                if let after { hover.postpone(entry, until: after) }
                accept(reply, sequence: sequence)
                if reply != nil && decoration?.enabled == true {
                    decoration?.clear()
                    schedule.request(Clock.now)
                }
            } catch { await fail(error) }
            started = nil
            pump()
            armWake()
        }
    }

    private func tick() {
        guard active, !closing else { return }
        let now = Clock.now
        guard parent.current, !Wire.stopped else { finish(nil, endedBy: .supervisor); return }
        if rest.suspended {
            if now >= heartbeat + 300 * Clock.ms {
                do { try Wire.report(.beat) } catch { finish(.channel); return }
                heartbeat = now
            }
            resumeIfSafe(now)
            return
        }
        guard let role = foreground() else { return }
        decoration?.expire(now)
        if role == .local && landing.presented && navigatingTo == nil && !requests.waiting {
            switch landing.check(at: now, fences: fences) {
            case .none, .awaitLaunch: break
            case .reconcile: schedule.request(Clock.now)
            case .expire, .launchExpired:
                // A sheet, slow launch or external activation can own input.
                // Relinquish this receiver without taking attention back.
                landing.hide()
                schedule.request(now)
            }
        }
        if now >= heartbeat + 300 * Clock.ms {
            guard started.map({ now - $0 < 1_200 * Clock.ms }) ?? true else { finish(.timeout); return }
            do { try Wire.report(.beat) } catch { finish(.channel); return }
            heartbeat = now
            rail?.pulse(now)
            if now >= sampled + 15 * Clock.second && started == nil {
                sampled = now
                Task {
                    if let receipt = await executor.sample(outline: decoration?.health, observedStream: observedStream), !closing {
                        try? Channel.send(Wire.encode(sample: receipt), to: STDOUT_FILENO)
                    }
                }
            }
        }
        let point = topology.pointer()
        let moved = point?.x != lastPointer?.x || point?.y != lastPointer?.y || point?.display != lastPointer?.display
        lastPointer = point
        if !followsPointer || role != .local || NSEvent.pressedMouseButtons != 0 {
            hover.reset()
        } else if moved {
            hover.visit(railState?.hoverMap[Hover.hit()], at: now)
            armWake()
        } else if hover.needsSample {
            // Window creation or a workspace switch can post a synthetic
            // move at the old position on the other display.
            hover.stationary(at: now)
        }
        guard started == nil, !requests.ready else { return }
        if !requests.waiting, let due = hover.deadline, due <= now, let entry = hover.take(at: now, hit: Hover.hit()) {
            follow(entry)
            return
        }
        guard schedule.ready(now) else { return }
        schedule.begin(now)
        if let next = applications.next(after: now) { schedule.request(next) }
        wake?.invalidate()
        wake = nil
        scheduledAt = nil
        started = now
        let sequence = fences.inbox.intent
        let generation = decoration?.generation
        Task {
            do {
                let cut = try await executor.observe(sequence: sequence, pointer: point, panels: decoration?.panels)
                if let followup = cut.followup { schedule.request(followup) }
                let route = requests.observed(sequence: sequence, slot: cut.update?.rail.selected,
                                              activation: fences.generation.load(ordering: .acquiring),
                                              now: Clock.now, ready: cut.ready, launchReady: cut.launchReady)
                accept(cut.update, sequence: sequence, publication: route)
                if let generation, let decoration, decoration.enabled, !closing, !rest.suspended {
                    let current = route == .normal && sequence == fences.inbox.intent && !landing.presented
                        && !streaming && !requests.ready
                    let pressed = NSEvent.pressedMouseButtons != 0
                    let submitted = decoration.receive(cut.outline, selected: railState?.selection, current: current,
                                                       pressed: pressed, since: now, generation: generation)
                    if submitted {
                        schedule.request(Clock.now + 35 * Clock.ms)
                    } else if current, !pressed, cut.update != nil, cut.outline == nil, railState?.selection != nil {
                        // A new layout cannot use the census that preceded its writes.
                        schedule.request(Clock.now)
                    }
                }
            } catch { await fail(error) }
            started = nil
            pump()
            armWake()
        }
    }

    private func fail(_ error: Error) async {
        guard !closing, !rest.suspended else { return }
        decoration?.clear()
        if error is WindowTransition, active {
            schedule.request(Clock.now + 10 * Clock.ms)
            return
        }
        let issue: TrialError
        switch error {
        case let reason as TrialError: issue = reason
        case let failure as WMFailure: issue = TrialError.failure(failure)
        case is PlanError: issue = .refused
        default: issue = .controller
        }
        if active, await executor.contain(issue) {
            // Consume this intent. Only the next passive census is scheduled.
            schedule.request(Clock.now + 150 * Clock.ms)
        } else if issue == .cancelled && active {
            finish(nil, endedBy: .interrupted)
        } else { finish(issue) }
    }

    private func finish(_ issue: TrialError?, hard: Bool = false, endedBy: EndReason = .failure) {
        guard !closing else { return }
        closing = true
        fences.cancel(hard: hard)
        requests.clear()
        timer?.invalidate()
        timer = nil
        wake?.invalidate()
        wake = nil
        fences.invalidations.continuation.finish()
        notices?.cancel()
        notices = nil
        if let motionMonitor { NSEvent.removeMonitor(motionMonitor) }
        motionMonitor = nil
        decoration?.stop()
        decoration = nil
        keyboard?.stop()
        keyboard = nil
        rail?.stop()
        rail = nil
        landing.hide()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
        Task {
            await executor.close(issue, observedStream: observedStream, endedBy: endedBy)
            exit(issue == nil ? 0 : 1)
        }
    }
}
