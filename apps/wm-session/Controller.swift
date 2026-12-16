import AppKit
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
    private var end: UInt64 = 0
    private var heartbeat: UInt64 = 0
    private var sampled: UInt64 = 0
    private var rest = SessionRest()
    private var started: UInt64?
    private var schedule = ObservationSchedule()
    private var wake: Timer?
    private var scheduledAt: UInt64?
    private var notices: Task<Void, Never>?
    private var lastPointer: PointerSample?
    private var hover = HoverState()
    private var motionMonitor: Any?
    private var timer: Timer?
    private var active = false
    private var observedStream = false
    private var closing = false
    private var requests: OwnerInbox { fences.inbox }
    private var navigatingTo: Int?
    private lazy var controls = Controls(topology) { [weak self] in self?.finish(nil, endedBy: .button) }
    private var rail: RailServer?
    private lazy var keys = Shortcuts { [weak self] command in self?.input(command) }
    private let landing = Landing()

    init() throws {
        let peer = try Lifetime(getppid())
        guard try peer.executable() == Lifetime(getpid()).executable(),
              case .prepare(let order) = try Wire.next(until: Clock.now + 2 * Clock.second)
        else { throw TrialError.channel }
        self.order = order
        parent = peer
        topology = try DisplayCut(session: SessionID(UUID().uuidString))
        executor = Executor(order, parent, topology, fences)
    }

    private var remaining: Int {
        guard !order.resident else { return 0 }
        let now = Clock.now
        return now < end ? Int((end - now + Clock.second - 1) / Clock.second) : 0
    }

    func run() async {
        do {
            try await executor.prepare()
            end = try await executor.waitForRelease()
            guard !closing else { return }
            try await executor.check()
            let count = try keys.install(until: end)
            observeChanges()
            let state = try await executor.start()
            guard !closing else { return }
            if let state, order.kind == .desktop {
                try attachRail(state)
            }
            if !order.resident { controls.show(remaining: remaining) }
            controls.update(state, remaining: remaining)
            if order.kind == .desktop, !order.independent, ForegroundGuard.current == .local,
               let state, !state.occupied.contains(state.selected) {
                landing.show(state.selected, on: topology)
            }
            lastPointer = topology.pointer()
            try Wire.report(.active(shortcuts: count))
            active = true
            if order.kind == .desktop {
                // A movement hint brings forward a hit test. No key events,
                // interception or stored paths. The heartbeat also detects
                // movement over our own windows and missing notifications.
                motionMonitor = NSEvent.addGlobalMonitorForEvents(matching: [
                    .mouseMoved, .leftMouseDown, .rightMouseDown, .otherMouseDown,
                    .leftMouseUp, .rightMouseUp, .otherMouseUp
                ]) { [weak self] event in
                    MainActor.assumeIsolated {
                        guard let self, self.active, !self.closing, !self.rest.suspended, !self.controls.stream else { return }
                        if event.type == .mouseMoved {
                            guard !self.hover.needsSample else { return }
                            self.hover.moved(at: Clock.now)
                            self.armWake()
                        } else {
                            self.resetHover()
                            if self.controls.state?.hasFloatLayer == true && NSEvent.pressedMouseButtons == 0 {
                                self.changed()
                            }
                        }
                    }
                }
                notices = Task { [weak self, events = fences.invalidations.stream] in
                    for await _ in events { self?.changed() }
                }
            }
            heartbeat = Clock.now
            timer = Timer(timeInterval: 0.10, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            if let timer { RunLoop.main.add(timer, forMode: .common) }
            if order.kind == .proof {
                for step in ProofStep.allCases {
                    guard !closing else { return }
                    let result = try await executor.step(step)
                    controls.update(result, remaining: remaining)
                    try await Task.sleep(for: .milliseconds(175))
                }
                finish(nil, endedBy: .proof)
            }
        } catch { fail(error) }
    }

    private func attachRail(_ state: RailState) throws {
        let rail = try RailServer(topology) { [weak self] slot in self?.input(.workspace(slot)) }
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
        for name in [NSWorkspace.didLaunchApplicationNotification,
                     NSWorkspace.didTerminateApplicationNotification, NSWorkspace.didHideApplicationNotification,
                     NSWorkspace.didUnhideApplicationNotification] {
            center.addObserver(self, selector: #selector(changed), name: name, object: nil)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(topologyChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    private func foreground() -> ForegroundGuard? {
        guard !rest.suspended else { return nil }
        let role = ForegroundGuard.current
        if order.resident && role == .locked { suspendSession(); return nil }
        if let issue = role.refusal(during: order.kind) { finish(issue, hard: true); return nil }
        if role == .stream { observedStream = true }
        if controls.stream != (role == .stream) {
            controls.stream = role == .stream
            controls.update(controls.state, remaining: remaining)
            resetHover()
            schedule.request(Clock.now)
        }
        return role
    }

    @objc private func activated() {
        if rest.suspended && ForegroundGuard.current != .locked { resumeSession() }
        guard !closing, let role = foreground() else { return }
        // Invalidate old pointer samples and launch attention in both
        // directions. The stream takes precedence over the empty-slot receiver.
        resetHover()
        if role == .stream { landing.hide() }
        _ = fences.generation.wrappingAdd(1, ordering: .acquiringAndReleasing)
        changed()
    }
    @objc private func changed() {
        guard active, !closing, !rest.suspended, order.kind == .desktop else { return }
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
        guard order.resident, active else { finish(.topology, hard: true); return }
        guard !closing else { return }
        rest.sleep()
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
        guard rest.ready(now), started == nil, let state = controls.state,
              CGDisplayIsAsleep(CGMainDisplayID()) == 0,
              ForegroundGuard.current != .locked,
              let info = CGSessionCopyCurrentDictionary() as? [String: Any],
              info[kCGSessionOnConsoleKey as String] as? Bool == true,
              info["CGSSessionScreenIsLocked"] as? Bool != true else { return }
        do {
            guard try DisplayCut(session: topology.session) == topology else { throw TrialError.topology }
            try attachRail(state)
            lastPointer = topology.pointer()
            fences.suspended.store(false, ordering: .releasing)
            rest.resumed()
            schedule.request(now)
        } catch { finish(.topology, hard: true) }
    }

    @objc private func stop() {
        if !rest.suspended { finish(.topology, hard: true) }
    }
    @objc private func topologyChanged() {
        if !rest.suspended && (try? DisplayCut(session: topology.session)) != topology { stop() }
    }

    private func input(_ command: Command) {
        guard !closing else { return }
        guard order.kind == .desktop, active else { finish(.cancelled); return }
        guard let role = foreground(), role.allows(command) else { return }
        let focus = FocusStamp(controls.state?.selection, activation: fences.generation.load(ordering: .acquiring))
        // A quick terminal chord can follow an in-flight selection before
        // its page reaches the bar. Only the matching committed home can
        // receive that launch. No other command inherits this hint.
        let home: Int? = switch command {
        case .launch(.ghostty), .launch(.yazi): navigatingTo ?? controls.state?.selected
        default: controls.state?.selected
        }
        guard requests.offer(command, at: Clock.now, pointer: topology.pointer(), focus: focus, home: home) else {
            NSSound.beep()
            return
        }
        resetHover()
        pump()
    }

    private func pump() {
        guard !closing, active, !rest.suspended, started == nil, let sample = requests.take() else { return }
        started = Clock.now
        navigatingTo = sample.destination
        Task {
            do {
                let reply = try await executor.command(sample)
                requests.finish(sample, verified: reply.navigationVerified)
                accept(reply, sequence: sample.sequence, source: sample)
            } catch {
                if error is WindowTransition {
                    requests.waitForObservation(sample, now: Clock.now)
                } else { requests.finish(sample, verified: false) }
                fail(error)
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
        controls.update(reply.rail, remaining: remaining)
        rail?.update(reply.rail)
        if reply.rail.hasFloatLayer { schedule.request(Clock.now + 10 * Clock.ms) }
        guard sequence == fences.inbox.intent || reply.navigationVerified else { return }
        if let n = reply.land {
            guard publication == .normal else { return }
            // A late response cannot pull attention away from a stream.
            guard let role = foreground() else { return }
            if role == .stream {
                guard let source, case .workspace(n) = source.command,
                      source.focus.activation == fences.generation.load(ordering: .acquiring) else { return }
            }
            landing.show(n, on: topology)
        } else if reply.rail.occupied.contains(reply.rail.selected) {
            landing.hide()
        }
    }

    private func resetHover() {
        hover.reset()
        lastPointer = topology.pointer()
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
            } catch { fail(error) }
            started = nil
            pump()
            armWake()
        }
    }

    private func tick() {
        guard active, !closing else { return }
        let now = Clock.now
        guard now < end else { finish(nil, endedBy: .timer); return }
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
        if role == .local && order.kind == .desktop && landing.presented && navigatingTo == nil && !requests.waiting {
            switch landing.check(at: now, fences: fences) {
            case .none, .awaitLaunch: break
            case .reconcile: schedule.request(Clock.now)
            case .expire: finish(.landingLost); return
            case .launchExpired: finish(.landingLaunchExpired); return
            }
        }
        if now >= heartbeat + 300 * Clock.ms {
            guard started.map({ now - $0 < 1_200 * Clock.ms }) ?? true else { finish(.timeout); return }
            do { try Wire.report(.beat) } catch { finish(.channel); return }
            heartbeat = now
            rail?.pulse(now)
            if order.resident && now >= sampled + 15 * Clock.second && started == nil {
                sampled = now
                Task {
                    if let receipt = await executor.sample(), !closing {
                        try? Wire.report(.sample(receipt))
                    }
                }
            }
            controls.update(controls.state, remaining: remaining)
        }
        guard order.kind == .desktop else { return }
        let point = topology.pointer()
        let moved = point?.x != lastPointer?.x || point?.y != lastPointer?.y || point?.display != lastPointer?.display
        lastPointer = point
        if role != .local || NSEvent.pressedMouseButtons != 0 {
            hover.reset()
        } else if moved {
            hover.visit(controls.state?.hoverMap[Hover.hit()], at: now)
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
        wake?.invalidate()
        wake = nil
        scheduledAt = nil
        started = now
        let sequence = fences.inbox.intent
        Task {
            do {
                let (update, followup, ready, launchReady) = try await executor.observe(sequence: sequence, pointer: point)
                if let followup { schedule.request(followup) }
                let route = requests.observed(sequence: sequence, slot: update?.rail.selected,
                                              activation: fences.generation.load(ordering: .acquiring),
                                              now: Clock.now, ready: ready, launchReady: launchReady)
                accept(update, sequence: sequence, publication: route)
            } catch { fail(error) }
            started = nil
            pump()
            armWake()
        }
    }

    private func fail(_ error: Error) {
        if error is WindowTransition, active, order.kind == .desktop {
            schedule.request(Clock.now + 10 * Clock.ms)
            return
        }
        if let error = error as? TrialError {
            if error == .cancelled && active {
                finish(nil, endedBy: Clock.now >= end ? .timer : .interrupted)
            } else { finish(error) }
        }
        else if let failure = error as? WMFailure {
            finish(TrialError.failure(failure))
        } else { finish(.controller) }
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
        keys.uninstall()
        rail?.stop()
        rail = nil
        controls.hide()
        landing.hide()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
        Task {
            await executor.close(issue, observedStream: observedStream, endedBy: endedBy)
            exit(issue == nil ? 0 : 1)
        }
    }
}
