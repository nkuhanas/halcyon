import AppKit
import Carbon
import DesktopCore
import Foundation
import OwnerDesktop

package enum WindowSession {
    private static let usage = "halcyon-wm status | check | rehearse | baseline SECONDS | prove | trial SECONDS [--stats] | restore"

    @MainActor package static func run(_ args: [String]) -> Int32 {
        signal(SIGPIPE, SIG_IGN)
        do {
            if args == ["--controller"] {
                let app = NSApplication.shared
                // LSUIElement bundles already have this policy. AppKit can
                // return false for an otherwise valid no-op policy change.
                if app.activationPolicy() != .accessory { _ = app.setActivationPolicy(.accessory) }
                guard app.activationPolicy() == .accessory else { throw TrialError.controller }
                let controller = try Controller()
                Task { @MainActor in await controller.run() }
                withExtendedLifetime(controller) { app.run() }
                return 1
            }
            if args == ["login"], LoginWM.installed {
                try LoginWM.run()
                return 0
            }
            if args == ["login-check"], LoginWM.installed {
                guard NativeWindow.trusted else { return 77 }
                try LoginWM.preflight()
                print("Ready · login identity authorized")
                return 0
            }
            if args == ["status"] || args == ["status", "--json"] {
                try status(json: args.count == 2)
                return 0
            }
            if args == ["restore"] { try restore(); return 0 }
            if args == ["check"] || args == ["rehearse"] {
                try check(peer: args == ["rehearse"])
                return 0
            }
            let stats = args.count == 3 && args[0] == "trial" && args[2] == "--stats"
            if args.count == 2 || stats, let seconds = Int(args[1]), (5...300).contains(seconds) {
                if args[0] == "baseline" {
                    try baseline(seconds)
                    return 0
                }
                if args[0] == "trial" {
                    try perform(.desktop, seconds: seconds, stats: stats)
                    return 0
                }
            }
            if args == ["prove"] {
                try perform(.proof, seconds: 9, stats: true)
                return 0
            }
            print(usage)
            return args == ["help"] ? 0 : 64
        } catch {
            if args == ["--controller"] {
                try? Wire.report(.failed(error as? TrialError ?? .controller))
                return 1
            }
            let reason: String
            switch error {
            case TrialError.unsafeSession: reason = "Use an unlocked local desktop with secure entry off and keys released."
            case TrialError.access: reason = "Accessibility unavailable in this launch context. No permission was requested."
            case TrialError.remoteInput: reason = "Start the handoff from a local app. You can return to Moonlight once Halcyon is active."
            case TrialError.sharedStream: reason = "Moonlight needs a workspace of its own for this trial."
            case TrialError.busy: reason = "Another handoff owns the trial lock."
            case TrialError.unrecovered, TrialError.restoreFailed:
                reason = "Recovery is pending. Run tools/wm.sh restore."
            case TrialError.disabled: reason = "AeroSpace must be in main mode before a trial."
            case TrialError.reusedWindow: reason = "A window identity was reused. The replacement was left alone."
            case TrialError.unconfirmedClose: reason = "The app did not confirm a close. The request was not repeated."
            case TrialError.unsettledWindow: reason = "WindowServer and Accessibility did not agree on a closing window."
            case TrialError.missingVisibility: reason = "Select an occupied workspace on each display and wait for the bar to settle."
            case TrialError.inventory: reason = "Window evidence changed or is incomplete. Retry check once the bar settles."
            case TrialError.topology: reason = "Need a stable, unlocked desktop with one or two independent displays."
            case TrialError.incompatible: reason = "The running installation or mode did not match the qualified build."
            case TrialError.timeout: reason = "Timed out waiting for a response. Check tools/wm.sh status."
            case TrialError.cancelled: reason = "Cancelled before the handoff finished."
            case TrialError.shortcut: reason = "Could not reserve every shortcut. Check tools/wm.sh status."
            case TrialError.lost: reason = "Lost contact with the original session. Check tools/wm.sh status."
            case TrialError.interruptedLayout: reason = "An interrupted layout could not be verified. No command was replayed."
            case TrialError.incompleteReturn: reason = "Some frames could not be confirmed before handing control back."
            case TrialError.landingLost: reason = "The empty workspace lost keyboard focus without a matching launch."
            case TrialError.landingLaunchExpired: reason = "The new process took focus but placement was still unconfirmed after 1.2 s."
            case TrialError.writeTimeout: reason = "An app did not confirm its frame after an AX timeout."
            case TrialError.writeRefused: reason = "An app refused a geometry change."
            case TrialError.frameMismatch: reason = "A window settled with a different origin and size."
            case TrialError.sizeMismatch: reason = "The window did not accept the requested tile size."
            case TrialError.originMismatch: reason = "The window did not settle at the requested position."
            case TrialError.parkMismatch: reason = "The outgoing window did not park safely."
            case TrialError.streamMismatch: reason = "The Moonlight window did not settle at the requested frame."
            case TrialError.readback: reason = "A live window frame could not be verified."
            case TrialError.changedFrame: reason = "A window changed before the next frame could be sent."
            case TrialError.focusChanged: reason = "Focus changed before dispatch."
            case TrialError.noTarget: reason = "The intended window was no longer exposed."
            case TrialError.capacity: reason = "Window discovery reached its safety limit."
            case TrialError.parking: reason = "There was no safe parking corner."
            case TrialError.refused: reason = "Layout would produce an invalid frame."
            case TrialError.unverified: reason = "Could not confirm every effect. Check tools/wm.sh status."
            case let issue as TrialError: reason = issue.rawValue
            case let issue as WMFailure: reason = issue.rawValue
            default: reason = "Cannot establish a safe, current session."
            }
            print("WM stopped · \(reason)")
            return 1
        }
    }

    static func worker() throws -> TrialChild {
        try TrialChild(Lifetime(getpid()).executable(), ["--controller"])
    }

    @MainActor private static func check(peer: Bool) throws {
        let inc = try Incumbent()
        guard try inc.mode() == .enabled else { throw TrialError.disabled }
        let displays = try DisplayCut(session: SessionID(UUID().uuidString))
        let inventory = try Inventory(displays: displays)
        let state = inventory.summary
        let cut = try ServerCut()
        let desk = try inventory.proposed(cut)
        print("Read only · AeroSpace enabled · AX available · \(state.displays) displays")
        print("\(state.joined) matched windows · 20 slots · visible \(state.visible) · selected \(desk.selected)")
        print("Publisher age \(state.ageMS) ms · partial coverage · no hotkeys or writes")
        if peer {
            try eligible()
            let lock = try Interlock()
            let token = try lock.prepare(pid: inc.lifetime.pid, birth: inc.lifetime.birth)
            defer { try? lock.recover(pid: inc.lifetime.pid, birth: inc.lifetime.birth) { throw TrialError.lease } }
            let child = try worker()
            defer { child.stop(graceMS: 400) }
            let request = Commission(.desktop, token, seconds: 5, fixture: nil)
            try child.send(Wire.encode(Direction.prepare(request)))
            let reply = try child.line(until: Clock.now + 6 * Clock.second)
            let event = try JSONDecoder().decode(Progress.self, from: reply)
            if case .failed(let issue) = event { throw issue }
            guard event == .ready(screens: state.displays, joined: state.joined) else { throw TrialError.inventory }
            try child.send(Wire.encode(Direction.stop))
            let result = try child.line(until: Clock.now + Clock.second)
            guard try JSONDecoder().decode(Progress.self, from: result) == .failed(.cancelled),
                  child.stop(graceMS: 400) != -1, try inc.mode() == .enabled else { throw TrialError.lost }
            print("PASS · separate controller agreed, cancelled and reaped before release")
        }
    }

    private static func restore() throws {
        let lock = try Interlock()
        if try lock.state() != .clean {
            try lock.requestStop()
            let deadline = Clock.now + 12 * Clock.second
            repeat {
                if try lock.state() == .clean { break }
                do {
                    if try lock.independent() {
                        try lock.recover(pid: 0, birth: 0) { try IndependentStart().resume() }
                    } else {
                        let inc = try Incumbent()
                        try lock.recover(pid: inc.lifetime.pid, birth: inc.lifetime.birth) { try inc.resume() }
                    }
                    break
                } catch TrialError.busy { usleep(50_000) }
            } while Clock.now < deadline
        }
        guard try lock.state() == .clean, try Incumbent().mode() == .enabled else { throw TrialError.restoreFailed }
        print("AeroSpace enabled · no native writer")
    }

    private static func baseline(_ seconds: Int) throws {
        let vendor = try Incumbent()
        let stream = try vendor.monitor(.enabled)
        guard let sampler = Sampler("incumbent", [vendor.lifetime.pid]) else { throw TrialError.process }
        for i in 0...(seconds * 4) {
            if i != 0 { usleep(250_000) }
            guard stream.quiet else { throw TrialError.lost }
            sampler.read()
        }
        guard let result = sampler.report(), result.samples == seconds * 4 + 1 else { throw TrialError.process }
        try publish(result)
    }

    @MainActor static func eligible() throws {
        guard !IsSecureEventInputEnabled(),
              NSEvent.pressedMouseButtons == 0,
              NSEvent.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
              let session = CGSessionCopyCurrentDictionary() as? [String: Any],
              session[kCGSessionOnConsoleKey as String] as? Bool == true,
              session["CGSSessionScreenIsLocked"] as? Bool != true,
              let front = NSWorkspace.shared.frontmostApplication, !front.isTerminated else {
            throw TrialError.unsafeSession
        }
        if let issue = ForegroundGuard(front.bundleIdentifier).refusal() { throw issue }
    }

    @MainActor private static func perform(_ kind: TrialKind, seconds: Int, stats: Bool) throws {
        try eligible()
        let owner = try Incumbent()
        guard try owner.mode() == .enabled else { throw TrialError.disabled }
        let topology = try DisplayCut(session: SessionID(UUID().uuidString))
        let baseline = try Inventory(displays: topology)
        let migration = Migration(owner)
        let locks = try Interlock()
        let signals = Interrupts()
        let child = try worker()
        let stage: TrialChild?
        if kind == .proof {
            guard let own = Bundle.main.executableURL?.resolvingSymlinksInPath() else { throw TrialError.fixture }
            stage = try TrialChild(own.deletingLastPathComponent().appendingPathComponent("halcyon-wm-stage").path,
                                   ["--disposable"])
        } else { stage = nil }
        let guardian = Guardian(locks, migration, child, fixture: stage)
        var result = Exercise(kind: kind)
        var counters: [Sampler] = []
        print("Watching for \(seconds)s maximum · Restore AeroSpace on screen or tools/wm.sh restore")
        fflush(nil)
        // No terminal output on the critical path. A stopped reader must
        // not be able to delay automatic restoration.
        let running: Result<Void, Error> = Result {
            try guardian.run(kind, seconds: seconds, stop: { signals.cancelled.load(ordering: .acquiring) },
                             beforePause: {
                try eligible()
                try topology.validate()
                let final = try baseline.compare(ServerCut())
                guard final.homes, final.front, final.frames == baseline.residents.count else {
                    throw TrialError.inventory
                }
            }) { event in
                switch event {
                case .ready(let screens, let joined):
                    result.screens = screens
                    result.joined = joined
                case .active(let shortcuts):
                    result.shortcuts = shortcuts
                    let streams = [migration.streamPID, Sampler.stream(of: child.pid)].compactMap { $0 }
                    counters = [
                        Sampler("guard-and-writer", [getpid(), child.pid]),
                        Sampler("compatibility-streams", streams),
                        Sampler("suspended-incumbent", [owner.lifetime.pid]),
                        stage.flatMap { Sampler("disposable-app", [$0.pid]) },
                    ].compactMap { $0 }
                case .verified(let name, let count, let us):
                    result.steps.append(.init(name: name, writes: count, microseconds: us))
                case .finished(let receipt): result.record(receipt)
                case .beat, .sample, .failed: break
                }
                for meter in counters { meter.read() }
            }
        }
        result.costs = counters.compactMap { $0.report() }
        result.restored = guardian.restored
        if guardian.restored {
            result.offMS = (guardian.returnedNS - guardian.offNS) / Clock.ms
            result.resumeMS = (guardian.returnedNS - guardian.resumingNS) / Clock.ms
            print("AeroSpace enabled · native writer reaped · \(result.offMS) ms handoff including return")
            fflush(nil)
            let deadline = Clock.now + (kind == .proof ? 22 : 1) * Clock.second
            repeat {
                if let observed = try? baseline.compare(ServerCut()) {
                    result.sameHomes = observed.homes
                    result.sameMembership = observed.membership
                    result.sameVisibility = observed.visibility
                    result.sameSelectedSlot = observed.selected
                    result.sameFront = observed.front
                    result.freshTable = observed.fresh
                    result.matchedFrames = observed.frames
                    if observed.fresh || kind == .desktop { break }
                }
                usleep(250_000)
                _ = RunLoop.current.run(mode: .default, before: Date())
            } while Clock.now < deadline
        }
        if stats { try publish(result) } else { result.showSummary() }
        try running.get()
        guard result.passed, try owner.mode() == .enabled else { throw TrialError.unverified }
        print("PASS · \(result.committed) layouts · \(result.changes) frame changes · \(result.shortcuts) shortcuts")
    }
}
