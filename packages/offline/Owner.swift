import DesktopCore
import WindowPlanner
import PlatformSimulator

extension DesktopSession {
    @discardableResult
    mutating func ownerEdit(_ edit: LayoutEdit, title: String? = nil) throws -> LayoutPlan {
        let step = try machine.prepare(edit, tick: UInt64(tick))
        let receipt = try machine.submit(step)
        retireStaleLayout()
        guard receipt.outcome == .verified else { throw DesktopFault.failedReadback }
        if let title {
            let notes = step.plan.notes.map(\.rawValue).joined(separator: ", ")
            let summary = "Readback \(receipt.fence.cursor.sequence) · \(step.command.edits.count) changed windows"
            record(.verified, title, notes.isEmpty ? summary : summary + " · " + notes)
        }
        return step.plan
    }

    private func selected() throws -> ManagedWindow {
        guard let w = selectedWindow else { throw DesktopFault.noSelection }
        return w
    }

    private func selectedOwner(_ id: UInt64) throws -> (SpaceID, ManagedWindow) {
        for (display, slot) in state.visible where state.trees[slot]?.space.kind == .owner {
            guard let tree = state.trees[slot] else { continue }
            if let w = tree.window(WindowID(session: Fixture.login, epoch: 1, generation: id)),
                let row = state.placed(w, in: slot), row.visible, row.display == display
            { return (slot, w) }
        }
        throw DesktopFault.scopeMismatch
    }

    private func resize(_ delta: Int) throws -> LayoutEdit {
        let slot = state.selected
        let current = try selected()
        guard let tree = state.trees[slot], tree.mask == nil, let parent = tree.parentShare(of: current.id)
        else { throw DesktopFault.unsupported }
        let amount = parent.share.numerator * 100 / parent.share.denominator + (parent.low ? delta : -delta)
        guard (5...95).contains(amount) else { throw PlanError.refused(.infeasible) }
        return .resize(current, slot, Fraction(amount, 100))
    }

    mutating func perform(_ action: DesktopAction, title: String) throws {
        let slot = state.selected
        switch action {
        case .agentArrange: try arrange()
        case .agentFault: try agentResize(fault: .partial(1))
        case .agentEdit: try agentModel(suppressReadback: false)
        case .agentDelay:
            guard waiting == nil, delayedLayout == nil else { throw DesktopFault.bounded }
            try agentResize(fault: .delay)
        case .agentFinish:
            guard activeLease, delayedLayout != nil else { throw DesktopFault.stalePlan }
            try finishAgentLayout()
        case .agentCancel:
            guard let lease, let job = delayedLayout?.job ?? waiting,
                  cancelHeld(channel: lease, id: job.id) else { throw DesktopFault.stalePlan }
            if broker.lookup(lease, id: job.id)?.status == .cancelled {
                record(.cancelled, "Queued resize cancelled", "Cancelled before issue. No layout sent.")
            }
        case .agentFocus: try requestForeground()
        case .allocate: try allocate()
        case .revoke: try revoke()
        case .secondary:
            broker.ownerIntent()
            if state.panels.count > 1 {
                if activeLease { try revoke(lostDisplay: true) }
                do {
                    try ownerEdit(.screens([Fixture.primary]), title: "Secondary removed")
                } catch {
                    if cleanupPending {
                        record(.unknown, "Cleanup pending", "Grant fenced. Agent frames may remain. Use Recover.")
                    }
                    throw error
                }
                if cleanupPending {
                    suspended = true
                    cleanupPending = false
                    record(.verified, "Allocation suspended", "Agent surfaces have no display. Owner attention preserved.")
                }
            } else {
                displayGeneration += 1
                let new = Fixture.secondary(displayGeneration)
                try ownerEdit(.screens([Fixture.primary, new]))
                record(.verified, "Display 2 reconnected", "New generation \(displayGeneration) · no grant restored")
            }
        case .fault:
            let step = try machine.prepare(resize(5), tick: UInt64(tick))
            guard step.command.edits.count > 1 else { throw DesktopFault.unsupported }
            let receipt = try machine.submit(step, fault: .partial(1))
            retireStaleLayout()
            guard receipt.outcome == .diverged else { throw DesktopFault.failedReadback }
            record(.unknown, "Partial resize", "One frame moved. The acknowledgement failed readback. Use Recover.")
        case .sourceGap:
            guard !activeLease, platform.completeMembership else { throw DesktopFault.unavailable }
            // Placement and attention cannot span an unobserved lifetime.
            broker.ownerIntent()
            if launch != nil {
                launch = nil
                record(.cancelled, "Launch retired", "The source changed before a window could be matched.")
            }
            machine.sourceGap()
            record(.unknown, "Observation gap", "Coverage is unknown. Use Recover for a complete new seed.")
        case .recover:
            let reseeding = platform.status.quality == .stale
            try recoverEffects()
            if !activeLease && state.allocations[Fixture.agent] != nil {
                try ownerEdit(.suspend(Fixture.agent, keepFold: preserveFold))
            }
            if cleanupPending { suspended = false }
            cleanupPending = false
            let detail = reseeding ? "Reconciled with a new source epoch." : "Exclusive rescue verified the confirmed frames."
            record(.verified, "Recovered", detail)
        case .select(let number):
            broker.ownerIntent()
            try navigate(to: Fixture.slot(number), title: title)
        case .switchBank:
            let other: Bank.Role = (Fixture.number(slot) ?? 1) > 10 ? .laptop : .external
            guard let target = state.remembered[other] else { throw DesktopFault.unavailable }
            broker.ownerIntent()
            try navigate(to: target, title: title)
        case .pick(let id):
            let (home, w) = try selectedOwner(id)
            broker.ownerIntent()
            try ownerEdit(.pick(w, home), title: title)
        case .newWindow, .split:
            let side: Side
            if case .split(let d) = action { side = try sideFor(d) }
            else {
                let frame = selectedWindow.flatMap { state.trees[slot]?.bounds[$0.id] }
                side = (frame?.height ?? 0) > (frame?.width ?? 0) ? .down : .right
            }
            broker.ownerIntent()
            try open(kind: .notes, title: "Notes \(nextWindow)", detail: "Local draft", direction: side)
        case .close:
            broker.ownerIntent()
            try close(selected(), in: slot)
        case .resize(let delta): try ownerEdit(resize(delta), title: title)
        case .float: try ownerEdit(.toggleFloat(selected(), slot), title: title)
        case .fullscreen: try ownerEdit(.toggleFullscreen(selected(), slot), title: title)
        case .solo: try ownerEdit(.toggleSolo(selected(), slot), title: title)
        case .move(let d): try ownerEdit(.move(selected(), slot, sideFor(d)), title: title)
        case .focus(let d):
            broker.ownerIntent()
            try ownerEdit(.focus(selected(), slot, sideFor(d)), title: title)
        case .send(let destination):
            try ownerEdit(.send(selected(), from: slot, to: Fixture.slot(destination), .init()), title: title)
        case .volume, .mute, .sleep:
            try providers.control(action)
            record(.verified, title, "Simulated control only")
        case .yazi:
            try reveal()
        case .ghostty:
            try scheduleTerminal()
        case .terminal:
            if let id = task.presentation {
                guard let home = state.trees.keys.first(where: { state.trees[$0]?.window(id) != nil }),
                      let window = state.trees[home]?.window(id) else { throw DesktopFault.presentationMissing }
                try close(window, in: home)
            } else {
                try open(kind: .terminal, title: "tmux", detail: "Build · pane 3", direction: .right)
            }
        }
    }

    private mutating func navigate(to target: SpaceID, title: String) throws {
        try ownerEdit(.navigate(target), title: title)
        // Committing navigation first lets the owner continue even if the
        // external display is too small for the other bank's minimum sizes.
        if state.standby != nil, state.policy.banks[0].slots.contains(target) {
            do { try ownerEdit(.screens(Array(state.panels.values))) }
            catch {
                record(.refused, "Bank two still folded", "Navigation succeeded. External reflow held · \(error)")
            }
        }
    }

    private func sideFor(_ direction: Direction) throws -> Side {
        guard let side = Side(rawValue: direction.rawValue) else { throw DesktopFault.unsupported }
        return side
    }

    private mutating func close(_ window: ManagedWindow, in slot: SpaceID) throws {
        try ownerEdit(.remove(window, slot))
        content.removeValue(forKey: window.id.generation)
        if task.presentation == window.id {
            task.presentation = nil
            record(.verified, "Terminal detached", "Build continues in pane \(task.pane) · same process lifetime")
        } else {
            record(.verified, "Window closed", "Only fixture instance \(window.id.generation) was retired.")
        }
    }

    private mutating func open(
        kind: AppKind, title: String, detail: String, direction: Side, ticket: LaunchTicket? = nil
    ) throws {
        guard content.count < 256 else { throw DesktopFault.bounded }
        let id = nextWindow
        var ticket = ticket
        if let ticket, !machine.platform.confirms(platform, covering: [ticket.destination]) {
            throw DesktopFault.uncertain
        }
        let match = try ticket?.locate(in: state, platformEpoch: platform.fence.source.epoch, next: id, at: tick)
        let instance = match?.row.witness.instance
        let window = Fixture.window(id, process: instance?.pid, birth: instance?.birth ?? id)
        if let match, match.row.id != window.id { throw DesktopFault.stalePlan }
        let home = match?.destination ?? state.selected
        let hint = ticket == nil ? selectedWindow?.id : match?.anchor
        try ownerEdit(.insert(window, home, Placement(direction: direction, anchor: hint)))
        nextWindow += 1
        content[id] = WindowContent(kind: kind, title: title, detail: detail)
        if kind == .terminal { task.presentation = window.id }
        // Placement and attention use separate checks. No delayed request can
        // acquire attention by reusing an earlier successful navigation.
        var select = ticket == nil
        if var ticket {
            do { try ticket.verify(readback) }
            catch {
                record(.unknown, "Instance placement uncertain", "Readback unavailable. No automatic relaunch.")
                return
            }
            if match?.attentionEligible == true, state.selected == home, state.trees[home]?.mask == nil {
                broker.issueAttention(ticket.attention) { select = true }
            }
        }
        if select, state.selected == home, state.trees[home]?.mask == nil {
            if ticket == nil { broker.ownerIntent() }
            try ownerEdit(.pick(window, home))
            record(.verified, "\(title) opened", "Instance \(id) · selected by an explicit owner action")
        } else {
            let consequence = selectedWindow?.id == window.id ? "first tile selected locally" : "no focus request"
            record(.verified, "\(title) placed", "\(home.rawValue) · \(consequence)")
        }
    }

    private mutating func reveal() throws {
        let target = SimulatedYazi.target
        var candidate = yazi
        guard candidate.reveal(target, directory: SimulatedYazi.directory, item: SimulatedYazi.item) else {
            throw DesktopFault.failedReadback
        }
        if !content.values.contains(where: { $0.kind == .yazi }) {
            try open(kind: .yazi, title: "Yazi", detail: "Y2 · tab 3 · \(SimulatedYazi.item)", direction: .down)
        }
        yazi = candidate
        record(.verified, "Yazi hover verified", "Y2 · tab 3 · \(SimulatedYazi.item) · other tabs and selection unchanged")
    }

    private mutating func scheduleTerminal() throws {
        guard launch == nil else { throw DesktopFault.bounded }
        guard machine.platform.confirms(platform, covering: [state.selected]) else { throw DesktopFault.uncertain }
        guard nextTicket < UInt64.max - 10_000 else { throw DesktopFault.bounded }
        let serial = nextTicket
        nextTicket += 1
        let deferred = scenario == .workflow && tick <= Self.duration - 8
        let ticket = try LaunchTicket(state: state, platformEpoch: platform.fence.source.epoch,
                                      serial: serial, lastWindow: nextWindow - 1,
                                      attention: broker.attentionTicket(), now: tick, due: deferred ? tick + 8 : tick)
        if !deferred {
            try open(kind: .ghostty, title: "Ghostty", detail: "Local shell", direction: .right, ticket: ticket)
            return
        }
        launch = ticket
        record(.pending, "Ghostty requested", "Ticket \(serial) · waiting for exact process birth")
    }

    mutating func finishLaunch() {
        guard let ticket = launch, tick >= ticket.due else { return }
        launch = nil
        do {
            try open(kind: .ghostty, title: "Ghostty", detail: "Deferred · \(ticket.destination.rawValue)",
                     direction: .down, ticket: ticket)
        } catch { record(.refused, "Placement withheld", String(describing: error)) }
    }
}
