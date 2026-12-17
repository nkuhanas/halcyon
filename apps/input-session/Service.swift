import AppKit
import DesktopProfile
import ClipboardServices
import HalcyonActivity
import HalcyonEvents
import PointerPolicy
import KeyboardSession
import Synchronization

private struct Evaluation: Sendable {
    let profile, settings: String
    let policy: PointerPolicy
}

/// One owner and one slow lane. A newer device inventory, user session,
/// profile or incumbent invalidates the older result before publication.
@MainActor
final class Service: NSObject {
    private let store = PointerStore.installed
    private let wheel = ScrollFilter()
    private let devices = Attachments()
    private let clipboard = ClipboardOwner()
    private let keyboard = KeyboardService(sender: Sender().map { device in { device.service($0) } })
    private let queue = DispatchQueue(label: "io.halcyon.input.attachments", qos: .userInitiated)
    private let generation = Mutex<UInt64>(0)
    private var token: EventToken?
    private var terminate: DispatchSourceSignal?
    private var pending: DispatchWorkItem?
    private var settling: DispatchWorkItem?
    private var busy = false
    private var dirty = false
    private var local = true
    private var awake = true
    private var stopping = false
    private var last: PointerStatus?
    private var retries = 0

    static var conflict: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: "com.lujjjh.LinearMouse").isEmpty
    }

    func run() throws {
        let lease = try store.claim()
        defer { close(lease) }
        let process = NSApplication.shared
        process.setActivationPolicy(.prohibited)
        Activity.start(.input)
        defer { Activity.finish() }
        signal(SIGTERM, SIG_IGN)
        signal(SIGPIPE, SIG_IGN)
        let stop = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        stop.setEventHandler { [weak self] in self?.shutdown() }
        terminate = stop
        stop.resume()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification,
                     NSWorkspace.sessionDidBecomeActiveNotification, NSWorkspace.sessionDidResignActiveNotification,
                     NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            center.addObserver(self, selector: #selector(system(_:)), name: name, object: nil)
        }
        token = EventSignal(.pointerPreferences).observe { [weak self] in self?.refresh() }
        devices.changed = { [weak self] in self?.attachmentChanged() }
        wheel.interrupted = { [weak self] in self?.recover() }
        defer {
            center.removeObserver(self)
            token?.cancel()
            pending?.cancel()
            settling?.cancel()
            clipboard.stop()
            keyboard.stop()
            devices.stop()
            wheel.stop()
            stop.cancel()
        }
        guard token != nil, devices.start() else {
            Activity.record(.error, .failed, .inventory)
            throw PointerFailure.invalid
        }
        keyboard.start()
        clipboard.selection = { [weak self] in self?.keyboard.selection($0) }
        keyboard.pickerResult = { [weak self] in self?.clipboard.pickerResult($0) }
        clipboard.bind(try? ProfileSnapshot.current().revision)
        attachmentChanged()
        process.run()
    }

    @objc private func system(_ event: Notification) {
        switch event.name {
        case NSWorkspace.willSleepNotification: awake = false
        case NSWorkspace.didWakeNotification: awake = true
        case NSWorkspace.sessionDidBecomeActiveNotification: local = true
        case NSWorkspace.sessionDidResignActiveNotification: local = false
        default:
            guard let app = event.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.bundleIdentifier == "com.lujjjh.LinearMouse" else { return }
        }
        attachmentChanged()
    }

    private func shutdown() {
        stopping = true
        clipboard.stop()
        keyboard.stop()
        generation.withLock { $0 &+= 1 }
        wheel.stop()
        token?.cancel()
        pending?.cancel()
        settling?.cancel()
        queue.async {
            DispatchQueue.main.async { NSApplication.shared.terminate(nil) }
        }
    }

    private func attachmentChanged() {
        clipboard.session(active: local, awake: awake)
        keyboard.attachment(active: local && awake)
        retries = 0
        wheel.stop()
        settling?.cancel()
        refresh()
        // A receiver may register its service after the USB notification.
        // One settling read, never a timer loop.
        guard awake && local else { return }
        let follow = DispatchWorkItem { [weak self] in
            guard let self, !stopping, local && awake else { return }
            keyboard.attachment(active: true)
            refresh()
        }
        settling = follow
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: follow)
    }

    private func recover() {
        wheel.stop()
        retries += 1
        Activity.record(.warning, .interrupted, .timeout)
        publish(.interrupted)
        if retries <= 3 { refresh(after: .milliseconds(250 * retries)) }
    }

    private func refresh(after delay: DispatchTimeInterval = .milliseconds(80)) {
        guard !stopping else { return }
        generation.withLock { $0 &+= 1 }
        guard pending == nil else { return }
        let item = DispatchWorkItem { [weak self] in
            self?.pending = nil
            self?.evaluate()
        }
        pending = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func evaluate() {
        guard !stopping else { return }
        if busy { dirty = true; return }
        guard local && awake && !Self.conflict else {
            wheel.stop()
            publish(local && awake ? .conflict : .paused)
            return
        }
        busy = true
        let stamp = generation.withLock { $0 }
        queue.async { [self] in
            let snapshot = try? ProfileSnapshot.current()
            let result = snapshot.flatMap { try? self.read(stamp, snapshot: $0) }
            DispatchQueue.main.async { [self] in
                busy = false
                if dirty { dirty = false; evaluate(); return }
                guard !stopping, stamp == generation.withLock({ $0 }), local, awake, !Self.conflict else { return }
                // A profile change is a privacy boundary even when the
                // Input process itself stays alive.
                clipboard.bind(snapshot?.revision)
                guard let result else {
                    wheel.stop()
                    publish(.unavailable)
                    return
                }
                let state = wheel.configure(result.policy.reverse)
                publish(state, result)
            }
        }
    }

    nonisolated private func read(_ stamp: UInt64, snapshot: ProfileSnapshot) throws -> Evaluation {
        guard let rules = snapshot.profile.pointers else { throw PointerFailure.invalid }
        let preferences = try store.read(snapshot.profile.id, defaults: rules)
        let hardware = try Hardware()
        let policy = PointerPolicy(preferences: preferences, inventory: hardware.inventory, port: hardware) {
            self.generation.withLock { $0 == stamp }
        }
        return Evaluation(profile: snapshot.revision, settings: preferences.revision, policy: policy)
    }

    private func publish(_ state: PointerStatus.Wheel, _ result: Evaluation? = nil) {
        let report = PointerStatus(profile: result?.profile ?? "", settings: result?.settings ?? "",
                                   states: result?.policy.states ?? [], wheel: state, reversed: wheel.reversed,
                                   passed: wheel.passed, interruptions: wheel.interruptions)
        guard report != last else { return }
        if state != last?.wheel || report.states != last?.states || last?.settings != report.settings {
            switch state {
            case .needsAccess: Activity.record(.warning, .accessNeeded, .access)
            case .unsupported, .unavailable: Activity.record(.error, .failed, .unavailable)
            case .conflict: Activity.record(.warning, .requestHeld, .busy)
            case .interrupted, .paused: break
            case .inactive, .ready:
                if report.states.contains(.refused) { Activity.record(.warning, .controlFailed, .writeRefused) }
                else if report.states.contains(.ambiguous) { Activity.record(.warning, .requestHeld, .inventory) }
                else if report.states.contains(.unconfirmed) { Activity.record(.warning, .controlFailed, .readback) }
                else { Activity.record(.info, last == nil ? .ready : .adjusted) }
            }
        }
        last = report
        queue.async { [store] in
            do {
                try store.publish(report)
                EventSignal(.pointerStatus).publish()
            } catch { Activity.record(.error, .failed, .storage) }
        }
    }
}
