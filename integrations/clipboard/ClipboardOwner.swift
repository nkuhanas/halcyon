import AppKit
import Carbon
import Foundation
import HalcyonActivity
import HalcyonEvents
import SuiteLink
import SuiteModel
import Synchronization

/// The only polling source for clipboard history. None exists while off.
/// Slow, promised data is requested off the input tap. An old result cannot
/// repopulate a cleared, locked or disabled history.
package struct Shelf: Sendable {
    package private(set) var mode: ClipboardReading.Mode = .off
    package private(set) var history = ClipboardHistory()
    package private(set) var last: Int?
    package private(set) var epoch: UInt64 = 0
    package var result: ServiceResult = .idle
    package init() {}

    package mutating func reset(_ mode: ClipboardReading.Mode, change: Int? = nil) {
        epoch &+= 1
        self.mode = mode
        history.clear()
        last = change
    }

    package mutating func receive(epoch: UInt64, permitted: Bool, change: Int, value: Clip?, now: UInt64) {
        guard self.epoch == epoch, mode == .active else { return }
        guard permitted else { reset(.restricted); return }
        history.expire(at: now)
        guard change != last else { return }
        last = change
        if let value { history.insert(value, at: now) }
    }

    package mutating func snapshot(details: Bool, now: UInt64) -> ClipboardReading {
        history.expire(at: now)
        var reply = ClipboardReading()
        reply.mode = mode
        reply.generation = history.generation
        reply.count = history.count
        reply.fileResult = result
        if details { reply.recent = history.previews }
        return reply
    }

    package mutating func forget(_ id: UUID) -> Bool { history.forget(id) }

    package mutating func suspend(keepingConsent: Bool) {
        let resume = keepingConsent && (mode == .active || mode == .paused)
        reset(resume ? .paused : .off)
        result = .idle
    }

    package mutating func clear(generation: UInt64, through change: Int) -> Bool {
        guard mode == .active, history.generation == generation else { return false }
        // An in-flight read may already be newer than the last committed
        // sample. Fence both its reply and its pasteboard generation.
        reset(mode, change: change)
        return true
    }

    package mutating func recall(_ id: UUID, now: UInt64) -> Clip? { history.get(id, at: now) }
}

private final class ClipboardGate: Sendable {
    let active = Mutex(true)
    func close() { active.withLock { $0 = false } }
    var open: Bool { active.withLock { $0 } }
}

@MainActor package final class ClipboardOwner: NSObject {
    private let host = ServiceHost<ClipboardAction, ClipboardReading>()
    private let lane = DispatchQueue(label: "io.halcyon.input.history", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var inFlight = false
    private var revision: String?
    private var accessGate: ClipboardGate?
    private var locked = false
    private var sleeping = false
    private var inactive = false
    private var shelf = Shelf()
    private var pending: ClipboardGate?
    private var accessible: Bool { revision != nil && !locked && !sleeping && !inactive }
    package var selection: ((FileTicket?) -> Void)?
    package var launcher: ((Bool) -> Void)?

    override package init() { super.init() }

    package func bind(_ selected: String?) {
        guard selected != revision else { return }
        stop()
        guard let selected else { return }
        do { try start(revision: selected) }
        catch {
            stop()
            Activity.record(.warning, .controlFailed, .clipboard)
        }
    }

    private func start(revision: String) throws {
        let signals = DistributedNotificationCenter.default()
        signals.addObserver(self, selector: #selector(lock), name: .init("com.apple.screenIsLocked"), object: nil)
        signals.addObserver(self, selector: #selector(unlock), name: .init("com.apple.screenIsUnlocked"), object: nil)
        self.revision = revision
        try host.listen(.clipboard, revision: revision) { [weak self] role, action, until in
            guard role.allows(action) else { return nil }
            // Only Settings may clear. Sample metadata on the authenticated
            // worker so a slow pasteboard server cannot block the event tap.
            let boundary: Int? = if case .clear = action { NSPasteboard.general.changeCount } else { nil }
            let job: Request? = DispatchQueue.main.sync {
                MainActor.assumeIsolated {
                    guard let self, self.revision == revision else { return nil }
                    return self.request(action, until: until, clearBoundary: boundary)
                }
            }
            guard let job else { return nil }
            switch job {
            case .done(let result): return result
            case .write(let clip, let local, let gate):
                guard gate.open, PacketIO.now < until else {
                    DispatchQueue.main.async { self?.finish(gate, ticket: nil, change: nil) }
                    return nil
                }
                let count = Board.publish(clip, to: .general, local: local)
                let ticket: FileTicket?
                if case .files(let paths) = clip, let count {
                    ticket = FileTicket(change: count, paths: paths, now: PacketIO.now)
                } else { ticket = nil }
                return DispatchQueue.main.sync {
                    MainActor.assumeIsolated {
                        guard let self, self.finish(gate, ticket: ticket, change: count) else { return nil }
                        return self.shelf.snapshot(details: false, now: PacketIO.now)
                    }
                }
            }
        }
    }

    package func stop() {
        guard revision != nil else { return }
        revision = nil
        DistributedNotificationCenter.default().removeObserver(self)
        host.stop()
        pause()
    }

    @objc private func lock() { locked = true; pause() }
    @objc private func unlock() { locked = false; resume() }

    package func session(active: Bool, awake: Bool) {
        inactive = !active
        sleeping = !awake
        if accessible { resume() } else { pause() }
    }

    private func pause() {
        accessGate?.close()
        accessGate = nil
        pending?.close()
        pending = nil
        selection?(nil)
        timer?.cancel()
        timer = nil
        // Lock and sleep can resume within this profile. stop() first
        // invalidates the revision, including during a live profile switch.
        shelf.suspend(keepingConsent: revision != nil)
        publish()
    }

    private func resume() {
        guard accessible, shelf.mode == .paused else { return }
        enable(gesture: false)
    }

    private enum Request: Sendable {
        case done(ClipboardReading)
        case write(Clip, Bool, ClipboardGate)
    }

    private func request(_ action: ClipboardAction, until: UInt64, clearBoundary: Int?) -> Request? {
        let now = PacketIO.now
        guard accessible, now < until else { return nil }
        switch action {
        case .status: break
        case .history: return .done(shelf.snapshot(details: true, now: now))
        case .remember(let value):
            if value {
                guard shelf.mode == .restricted || shelf.mode == .off else { return nil }
                enable(gesture: true)
            } else {
                accessGate?.close()
                accessGate = nil
                timer?.cancel()
                timer = nil
                shelf.reset(.off)
                publish()
            }
        case .files(let paths):
            guard pending == nil, Clip.valid(paths) else { return nil }
            return write(.files(paths), local: false)
        case .restore(let id):
            guard pending == nil, shelf.mode == .active, let clip = shelf.recall(id, now: now) else { return nil }
            return write(clip, local: true)
        case .launcher(let open): launcher?(open)
        case .copy(let text):
            // Works whether or not history is kept. The same size limit as a history entry.
            guard pending == nil, (1...ClipboardHistory.maxEntry).contains(Clip.text(text).size) else { return nil }
            return write(.text(text), local: true)
        case .forget(let id):
            guard shelf.forget(id) else { return nil }
            publish()
        case .clear(let generation):
            guard let clearBoundary, shelf.clear(generation: generation, through: clearBoundary) else { return nil }
            publish()
        }
        return .done(shelf.snapshot(details: false, now: now))
    }

    private func write(_ clip: Clip, local: Bool) -> Request {
        let gate = ClipboardGate()
        pending = gate
        return .write(clip, local, gate)
    }

    @discardableResult private func finish(_ gate: ClipboardGate, ticket: FileTicket?, change: Int?) -> Bool {
        guard pending === gate else { return false }
        pending = nil
        guard accessible else { return false }
        selection?(ticket)
        shelf.result = change == nil ? .unconfirmed : .confirmed
        if change == nil { Activity.record(.warning, .controlFailed, .clipboard) }
        publish()
        return change != nil
    }

    package func pickerResult(_ result: ServiceResult) {
        guard accessible else { return }
        shelf.result = result
        if result != .confirmed && result != .working { Activity.record(.warning, .controlFailed, .selection) }
        publish()
    }

    private func enable(gesture: Bool) {
        shelf.reset(.requesting)
        let epoch = shelf.epoch
        let gate = ClipboardGate()
        accessGate?.close()
        accessGate = gate
        lane.async { [weak self] in
            guard gate.open else { return }
            let board = NSPasteboard.general
            // macOS registers the app in Paste from Other Apps on its first
            // programmatic access. Only Enable can initiate that request.
            if gesture, board.accessBehavior == .default { _ = board.pasteboardItems?.first?.types }
            let access = board.accessBehavior == .alwaysAllow
            let count = board.changeCount
            DispatchQueue.main.async {
                guard let self, self.accessible, self.shelf.epoch == epoch else { return }
                self.shelf.reset(access ? .active : .restricted, change: count)
                if access { self.schedule() }
                self.publish()
            }
        }
        publish()
    }

    private func schedule() {
        let source = DispatchSource.makeTimerSource(queue: .main)
        source.schedule(deadline: .now() + .milliseconds(600), repeating: .milliseconds(600),
                        leeway: .milliseconds(150))
        source.setEventHandler { [weak self] in self?.poll() }
        timer = source
        source.resume()
    }

    private func poll() {
        guard accessible, shelf.mode == .active, !inFlight, let gate = accessGate else { return }
        let epoch = shelf.epoch, last = shelf.last
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier?.lowercased() ?? ""
        let excluded = front.isEmpty || ["keepass", "1password", "bitwarden", "passwords", "keychainaccess"]
            .contains(where: front.contains)
        inFlight = true
        lane.async { [weak self] in
            let board = NSPasteboard.general
            let access = board.accessBehavior == .alwaysAllow
            let count = board.changeCount
            let read = access && last != count && !excluded && !IsSecureEventInputEnabled() && gate.open
            let clip = read ? Board.read(board, change: count) : nil
            DispatchQueue.main.async {
                guard let self else { return }
                self.inFlight = false
                let prior = self.shelf.history.generation
                self.shelf.receive(epoch: epoch, permitted: access, change: count, value: clip, now: PacketIO.now)
                if self.shelf.mode != .active {
                    self.timer?.cancel()
                    self.timer = nil
                }
                if prior != self.shelf.history.generation { self.publish() }
            }
        }
    }

    private func publish() { EventSignal(.clipboardStatus).publish() }
}
