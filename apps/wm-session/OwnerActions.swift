import AppKit
import DesktopCore
import OwnerDesktop
import WindowPlanner

private struct Superseded: Error {}

struct Feedback: Sendable {
    let rail: RailState
    let land: Int?
    let landingDisplay: DisplayID?
    let navigationVerified: Bool
    init(_ tx: Transactions, _ status: String, land: Bool = false,
         landingDisplay: DisplayID? = nil, navigationVerified: Bool = false) {
        self.landingDisplay = landingDisplay
        self.navigationVerified = navigationVerified
        rail = RailState(tx.desk, status)
        self.land = land ? tx.desk.selected : nil
    }
}

extension Executor {
    var activation: UInt64 { fences.generation.load(ordering: .acquiring) }
    var intent: UInt64 { fences.inbox.intent }
    var foreground: pid_t? { NSWorkspace.shared.frontmostApplication?.processIdentifier }

    func front(_ frames: NativeFrames) -> NativeWindow? {
        // Do not synchronously ask a launching process about focus
        // before it has even published a manageable window.
        guard let pid = foreground, frames.windows.values.contains(where: { $0.life.pid == pid }),
              let window = NativeWindow.focused(pid) else { return nil }
        return frames.windows.values.first { item in
            item.life.pid == pid && item.life.current && CFEqual(item.element, window)
        }
    }

    func primary() throws -> (NativeFrames, Transactions) {
        guard let port, let transactions else { throw TrialError.lease }
        try port.authorized()
        return (port, transactions)
    }

    private func withheld(_ sample: Sample, _ reason: LaunchCounts.Withheld, _ desk: Transactions,
                          _ status: String) -> Feedback {
        if sample.command.launches {
            launches.lastWithheld = reason
            launches.withheld = (launches.withheld ?? 0) + 1
        }
        return Feedback(desk, status)
    }

    enum Response: Sendable {
        case unchanged
        case applied(Feedback)
    }

    // Always enter the ordinary inbox before testing for a repeat. A
    // settled repeat has no frame read, focus call, checkpoint or rail
    // publication. A pointer transfer needs independent permission.
    func dispatch(_ sample: Sample, cursor: Bool) throws -> (Response, WorkspaceCursor?) {
        let response: Response
        let before = transactions?.desk.selection?.alias, dispatched = activation
        var outcome = "Not completed"
        defer { log(sample, outcome, before, dispatched) }
        if let tx = transactions, tx.repeatsSelection(sample), departures.pending.isEmpty,
           !closes.affects(tx.desk.selected), fences.inbox.current(sample.sequence) {
            response = .unchanged
            outcome = "Unchanged"
        } else {
            let reply = try command(sample)
            outcome = reply.rail.status
            guard reply.navigationVerified else { return (.applied(reply), nil) }
            response = .applied(reply)
        }
        guard cursor, sample.sequence == intent,
              let tx = transactions, !tx.uncertain, let frames = port,
              let transfer = WorkspaceCursor(sample, committed: tx.desk),
              !frames.hasStream(in: tx.desk.selected, desk: tx.desk),
              (try? frames.authorized()) != nil else { return (response, nil) }
        return (response, transfer)
    }

    private func log(_ sample: Sample, _ outcome: String, _ before: UInt64?, _ dispatched: UInt64) {
        let entry = CommandTrace(at: Int64(Date().timeIntervalSince1970 * 1000), route: sample.command.route,
                                  chosen: sample.focus.chosen, outcome: outcome, stamped: sample.focus.activation,
                                  dispatched: dispatched, focusedBefore: before,
                                  focusedAfter: transactions?.desk.selection?.alias, frontmost: foreground)
        trail.append(entry)
        trace.commands.append(entry)
        if trace.commands.count > 200 { trace.commands.removeFirst(trace.commands.count - 200) }
        traces?.submit(trace)
        if trail.count > 24 { trail.removeFirst(trail.count - 24) }
    }

    private func command(_ sample: Sample) throws -> Feedback {
        let started = Clock.now
        let (frames, tx) = try primary()
        let workspace = sample.destination != nil
        guard workspace ? fences.inbox.current(sample.sequence)
                        : fences.inbox.permitsEdit(sample, at: Clock.now) else {
            return withheld(sample, sample.sequence == intent ? .expired : .superseded, tx, "Request superseded")
        }
        let current = foreground
        guard ForegroundGuard.current.allows(sample.command) else {
            return withheld(sample, .stream, tx, "Moonlight")
        }
        guard departures.pending.isEmpty else {
            if workspace || sample.localLaunch { throw WindowTransition() }
            return withheld(sample, .closing, tx, "Window closing")
        }
        // Absolute navigation does not operate on the previously focused
        // window. Its delayed application activation cannot veto a later key.
        if sample.localLaunch {
            if closes.affects(tx.desk.selected) || launching != nil || arrival != nil { throw WindowTransition() }
            if case .launch(let destination) = sample.command { return try launch(.route(destination), sample, frames, tx) }
        }
        let selected = workspace ? nil : front(frames)
        guard sample.focus.permits(sample.command, focused: selected?.id, activation: activation) else {
            return withheld(sample, .focus, tx, "Focus changed")
        }
        // A stream keeps a workspace to itself.
        if selected?.isStream == true, case .send(let n) = sample.command,
           tx.desk.layout.trees[Slot.id(n)]?.members.isEmpty == false {
            return Feedback(tx, "Workspace occupied")
        }
        switch sample.command {
        case .close:
            guard let target = selected, tx.desk.exposed(target.id) else { return Feedback(tx, "No focused window") }
            guard !closes.contains(target.id) else { return Feedback(tx, "Close pending") }
            guard let slot = tx.desk.home(target.id).flatMap(Slot.number) else { return Feedback(tx, "No home") }
            var dispatched = false, reply = true
            do {
                try target.requestClose {
                    try frames.grant.check(target)
                    guard self.intent == sample.sequence, self.foreground == current,
                          sample.focus.chosen || self.activation == sample.focus.activation, target.ownsFocus() else {
                        throw WMFailure.focusChanged
                    }
                    dispatched = true
                }
            } catch WMFailure.unsupported { return Feedback(tx, "Close withheld") }
            catch WMFailure.noTarget { return Feedback(tx, "Close is off in the app") }
            catch WMFailure.focusChanged { return Feedback(tx, "Focus changed") }
            catch WMFailure.missingWindow { throw WindowTransition() }
            catch WMFailure.noReadback {
                guard dispatched else { throw WindowTransition() }
                // Some apps exit before AX replies. Require independent
                // retirement evidence and never press the button a second time.
                reply = false
            }
            closes.sent(target.id, in: slot, reply: reply, now: Clock.now, sequence: sample.sequence)
            fences.invalidations.continuation.yield(())
            return Feedback(tx, reply ? "Close requested" : "Checking close")
        case .launch(let destination):
            return try launch(.route(destination), sample, frames, tx)
        case .open(let bundle):
            return try launch(.bundle(bundle), sample, frames, tx)
        case .terminal(let directory):
            return try launch(.terminal(directory), sample, frames, tx)
        case .workspace, .window: break
        default:
            if case .send(let n) = sample.command, frames.hasStream(in: n, desk: tx.desk) {
                return Feedback(tx, "Reserved for stream")
            }
            guard let selected, tx.desk.exposed(selected.id) else {
                return Feedback(tx, "No eligible window")
            }
        }
        let request = OwnerIntent(sample.command, target: selected?.id, pointer: sample.pointer)
        let outcome: Outcome
        do {
            if let slot = sample.destination {
                let pick: UInt64? = if case .window(_, let alias) = sample.command { alias } else { nil }
                guard let result = try tx.navigate(slot, pick: pick, current: { fences.inbox.current(sample.sequence) }, beforeDispatch: {
                    guard ForegroundGuard.current.allows(sample.command) else { throw WMFailure.focusChanged }
                }) else {
                    if fences.inbox.current(sample.sequence) {
                        return Feedback(tx, "Previous workspace restored", land: tx.desk.selection == nil)
                    }
                    return Feedback(tx, "Request superseded")
                }
                outcome = result
            } else {
                func authorizeEdit() throws {
                    guard ForegroundGuard.current.allows(sample.command),
                          selected?.ownsFocus() == true, sample.focus.chosen || activation == sample.focus.activation else {
                        throw WMFailure.focusChanged
                    }
                    guard fences.inbox.permitsEdit(sample, at: Clock.now) else { throw Superseded() }
                }
                if case .send = sample.command {
                    guard let result = try tx.send(request, beforeDispatch: authorizeEdit, continuing: {
                        guard ForegroundGuard.current.allows(sample.command) else { throw WMFailure.focusChanged }
                    }) else { return Feedback(tx, "Move not applied") }
                    outcome = result
                } else {
                    outcome = try tx.apply(.owner(request), beforeDispatch: authorizeEdit)
                }
            }
        } catch WMFailure.focusChanged { return Feedback(tx, "Focus changed") }
        catch is Superseded { return Feedback(tx, "Request superseded") }
        catch PlanError.refused(let issue) {
            return Feedback(tx, issue == .boundary ? "At edge" : "Layout held")
        }
        timings.record(received: sample.at, started: started, firstSubmission: outcome.firstSubmission, committed: Clock.now)
        focusShieldUntil = Clock.now + 300 * Clock.ms
        func result(_ status: String, land: Bool = false) -> Feedback {
            Feedback(tx, status, land: land, navigationVerified: workspace)
        }
        guard fences.inbox.current(sample.sequence) else { return result("Request superseded") }
        if let id = outcome.attention, let destination = frames.windows[id] {
            if try focus(destination, in: frames, sequence: sample.sequence,
                         before: workspace ? foreground : current, workspace: workspace) {
                return result("Workspace \(tx.desk.selected)")
            }
            guard fences.inbox.current(sample.sequence) else { return result("Request superseded") }
            if let previous = selected ?? front(frames), !tx.desk.exposed(previous.id), previous.ownsFocus() {
                return result("Focus withheld", land: true)
            }
            return result("Focus unchanged")
        }
        // An empty logical workspace must not leave input going to a
        // parked application. Use Halcyon's transparent key receiver.
        return result("Workspace \(tx.desk.selected)", land: workspace || intent == sample.sequence)
    }

    func focus(_ item: NativeWindow, in frames: NativeFrames, sequence: UInt64, before: pid_t?,
               workspace: Bool = false) throws -> Bool {
        try frames.grant.check(item)
        guard sequence == intent, fences.inbox.current(sequence) else { return false }
        guard ForegroundGuard.current.allowsFocus(onStream: item.isStream, workspace: workspace) else { return false }
        if item.ownsFocus() { return true }
        guard intent == sequence else { return false }
        do {
            func authorize() throws {
                try frames.grant.check(item)
                guard self.intent == sequence, self.fences.inbox.current(sequence),
                      ForegroundGuard.current.allowsFocus(onStream: item.isStream, workspace: workspace),
                      self.foreground == before || self.foreground == item.life.pid else {
                    throw WMFailure.focusChanged
                }
            }
            try item.validateRaise()
            try authorize()
            if let transactions, try focusBeneathFloat(item, in: frames, transactions, sequence: sequence) { return true }
            try authorize()
            try item.raise()
            if !item.active {
                try authorize()
                try item.activate()
            }
            return try verifyFocus(item, in: frames, sequence: sequence)
        } catch is WMFailure { return false }
    }

    func verifyFocus(_ item: NativeWindow, in frames: NativeFrames, sequence: UInt64) throws -> Bool {
        let end = Clock.now + 160 * Clock.ms
        while Clock.now < end, intent == sequence {
            try frames.grant.check(item)
            if item.ownsFocus() { return true }
            guard sequence == intent else { return false }
            usleep(8_000)
        }
        return false
    }

    private func launch(_ destination: LaunchTarget, _ sample: Sample,
                        _ frames: NativeFrames, _ tx: Transactions) throws -> Feedback {
        guard launching == nil && arrival == nil else { return withheld(sample, .previousLaunch, tx, "Launch pending") }
        guard sample.home == tx.desk.selected else { return withheld(sample, .destination, tx, "Destination changed") }
        guard let spec = try? LaunchSpec(destination) else { return withheld(sample, .unavailable, tx, "Launcher unavailable") }
        let origin = LaunchOrigin(tx.desk, sequence: sample.sequence, pointer: sample.pointer,
                                  activation: sample.focus.activation, at: Clock.now,
                                  expires: Clock.now + 6 * Clock.second)
        let snapshot = try ServerCut()
        if sample.localLaunch && !frames.losses(snapshot, pending: departures.pending).isEmpty {
            throw WindowTransition()
        }
        let previous = Set(snapshot.rows.keys.map(UInt64.init))
        let configuration = LaunchSpec.configuration(for: destination, arguments: spec.arguments)
        let url = URL(fileURLWithPath: spec.path)
        try frames.grant.check()
        let focused = front(frames)?.id
        try frames.grant.check()
        let reserved = frames.hasStream(in: tx.desk.selected, desk: tx.desk)
        guard ForegroundGuard.current.allows(sample.command),
              sample.mayLaunch(in: tx.desk, focused: focused, activation: activation,
                               localReceiver: foreground == getpid(), latest: intent, now: Clock.now,
                               streamReserved: reserved)
        else {
            let reason: LaunchCounts.Withheld = if reserved || ForegroundGuard.current != .local { .stream }
                else if sample.sequence != intent { .superseded }
                else if !sample.fresh(at: Clock.now) { .expired }
                else { .focus }
            return withheld(sample, reason, tx, "Launch superseded")
        }
        launching = origin
        launches.requested += 1
        launches.awaiting = .process
        tiling.requested(received: sample.at, sent: Clock.now)
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { [weak self] app, _ in
            let callback = Clock.now
            let life: Lifetime?
            if let app, app.bundleIdentifier == spec.bundle {
                life = try? Lifetime(app.processIdentifier)
            } else { life = nil }
            Task { await self?.opened(life, origin, previous, callback) }
        }
        return Feedback(tx, "Launch requested")
    }

    func retireLaunch() {
        launching = nil
        arrival = nil
        launches.awaiting = nil
        launchProbe.clear()
    }

    private func opened(_ life: Lifetime?, _ origin: LaunchOrigin, _ previous: Set<UInt64>, _ callback: UInt64) {
        guard launching?.sequence == origin.sequence else { return }
        retireLaunch()
        fences.invalidations.continuation.yield(())
        guard let life, life.current, Clock.now < origin.expires, let port, (try? port.authorized()) != nil else {
            return
        }
        launches.started += 1
        launches.awaiting = .surface
        tiling.started(at: callback)
        launchProbe.restart(at: Clock.now)
        arrival = LaunchMatch(process: UInt64(life.pid), birth: life.birth, origin: origin, previous: previous)
    }
}
