import AppKit
import DesktopCore
import OwnerDesktop
import WindowPlanner

struct Feedback: Sendable {
    let rail: RailState
    let land: Int?
    init(_ tx: Transactions, _ status: String, land: Bool = false) {
        rail = RailState(tx.desk, status)
        self.land = land ? tx.desk.selected : nil
    }
}

extension Executor {
    var intent: UInt64 { fences.intent.load(ordering: .acquiring) }
    var foreground: pid_t? { NSWorkspace.shared.frontmostApplication?.processIdentifier }

    func front(_ frames: NativeFrames) -> NativeWindow? {
        guard let pid = foreground, let window = NativeWindow.focused(pid) else { return nil }
        return frames.windows.values.first { item in
            item.life.pid == pid && item.life.current && CFEqual(item.element, window)
        }
    }

    func primary() throws -> (NativeFrames, Transactions) {
        guard order.kind == .desktop, let port, let transactions else { throw TrialError.lease }
        try port.authorized()
        return (port, transactions)
    }

    func command(_ sample: Sample) throws -> Feedback {
        let (frames, tx) = try primary()
        guard sample.sequence == intent, Clock.now < sample.at + 700 * Clock.ms else {
            return Feedback(tx, "Request superseded")
        }
        let current = foreground
        let selected = front(frames)
        switch sample.command {
        case .close:
            guard let target = selected, tx.desk.exposed(target.id) else { return Feedback(tx, "No focused window") }
            do {
                try target.requestClose {
                    try frames.grant.check(target)
                    guard self.intent == sample.sequence, self.foreground == current else {
                        throw WMFailure.focusChanged
                    }
                }
            } catch WMFailure.unsupported { return Feedback(tx, "Close withheld") }
            catch WMFailure.focusChanged { return Feedback(tx, "Focus changed") }
            return Feedback(tx, "Close requested")
        case .launch(let destination):
            return try launch(destination, sample, frames, tx)
        case .workspace: break
        default:
            guard let selected, tx.desk.exposed(selected.id), !selected.isStream else {
                return Feedback(tx, "No eligible window")
            }
        }
        let request = OwnerIntent(sample.command, target: selected?.id, pointer: sample.pointer)
        let outcome: Outcome
        do {
            outcome = try tx.apply(.owner(request))
        } catch PlanError.refused(let issue) {
            return Feedback(tx, issue == .boundary ? "At edge" : "Layout held")
        }
        focusShieldUntil = Clock.now + 300 * Clock.ms
        if let id = outcome.attention, let destination = frames.windows[id] {
            if try focus(destination, in: frames, sequence: sample.sequence, before: current) {
                return Feedback(tx, "Workspace \(tx.desk.selected)")
            }
            if let selected, selected.ownsFocus(), !tx.desk.exposed(selected.id) {
                return Feedback(tx, "Focus withheld", land: true)
            }
            return Feedback(tx, "Focus unchanged")
        }
        // An empty logical workspace must not leave input going to a
        // parked application. Land on Halcyon's own visible launch panel.
        return Feedback(tx, "Workspace \(tx.desk.selected)", land: intent == sample.sequence)
    }

    func focus(_ item: NativeWindow, in frames: NativeFrames, sequence: UInt64, before: pid_t?) throws -> Bool {
        try frames.grant.check(item)
        guard order.kind == .desktop, sequence == intent else { return false }
        if item.ownsFocus() { return true }
        do {
            try item.raise {
                try frames.grant.check(item)
                guard self.intent == sequence, self.foreground == before || self.foreground == item.life.pid else {
                    throw WMFailure.focusChanged
                }
            }
            let end = Clock.now + 160 * Clock.ms
            while Clock.now < end, intent == sequence {
                try frames.grant.check(item)
                if item.ownsFocus() { return true }
                usleep(8_000)
            }
        } catch is WMFailure { return false }
        return false
    }

    private func launch(_ destination: Destination, _ sample: Sample,
                        _ frames: NativeFrames, _ tx: Transactions) throws -> Feedback {
        guard launching == nil && arrival == nil else { return Feedback(tx, "Launch pending") }
        guard let spec = try? LaunchSpec(destination) else { return Feedback(tx, "Launcher unavailable") }
        let origin = LaunchOrigin(tx.desk, sequence: sample.sequence, pointer: sample.pointer,
                                  expires: Clock.now + 6 * Clock.second)
        let snapshot = try ServerCut()
        let previous = Set(snapshot.rows.keys.map(UInt64.init))
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.arguments = spec.arguments
        configuration.createsNewApplicationInstance = spec.fresh
        configuration.activates = !spec.fresh
        configuration.promptsUserIfNeeded = false
        let url = URL(fileURLWithPath: spec.path)
        try frames.grant.check()
        guard intent == sample.sequence else { return Feedback(tx, "Launch superseded") }
        launching = origin
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { [weak self] app, _ in
            let life: Lifetime?
            if let app, app.bundleIdentifier == spec.bundle {
                life = try? Lifetime(app.processIdentifier)
            } else { life = nil }
            Task { await self?.opened(life, origin, previous) }
        }
        return Feedback(tx, "Launch requested")
    }

    private func opened(_ life: Lifetime?, _ origin: LaunchOrigin, _ previous: Set<UInt64>) {
        guard launching?.sequence == origin.sequence else { return }
        launching = nil
        guard let life, life.current, Clock.now < origin.expires, let port, (try? port.authorized()) != nil else {
            return
        }
        arrival = LaunchMatch(process: UInt64(life.pid), birth: life.birth, origin: origin, previous: previous)
    }
}
