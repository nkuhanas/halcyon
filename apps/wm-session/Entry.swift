import AppKit
import DesktopProfile
import Carbon
import BarChild
import DesktopCore
import Foundation
import OwnerDesktop

package enum WindowSession {
    private static let usage = "halcyon-wm status | check | rehearse | baseline SECONDS"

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
            if args == ["profile-check"] {
                guard let snapshot = ProfileSnapshot.installed, !Shortcut.installed.isEmpty else {
                    throw TrialError.incompatible
                }
                if snapshot.profile.integrations.contains(.loginApps) { _ = try LoginWM.startupFile() }
                print(snapshot.revision)
                return 0
            }
            if args == ["login"], LoginWM.installed {
                try LoginWM.run()
                return 0
            }
            if args == ["login-check"], LoginWM.installed {
                guard NativeWindow.trusted else { return 77 }
                // The installer distinguishes loss of consent from a
                // transient foreground or held-input race. The resident
                // guardian still rechecks the real session before arming.
                do { try LoginWM.preflight() }
                catch TrialError.remoteInput, TrialError.unsafeSession { return EX_TEMPFAIL }
                print("Ready · login identity authorized")
                return 0
            }
            if args == ["status"] || args == ["status", "--json"] {
                try status(json: args.count == 2)
                return 0
            }
            if args.isEmpty, LoginWM.installed {
                _ = try BarChild.capture("/bin/launchctl", ["kickstart", "gui/\(getuid())/io.halcyon.wm"],
                                         timeout: 5 * Clock.second, limit: 4096)
                return 0
            }
            if args == ["check"] || args == ["rehearse"] {
                try check(peer: args == ["rehearse"])
                return 0
            }
            if args.count == 2, args[0] == "baseline", let seconds = Int(args[1]), (5...300).contains(seconds) {
                try baseline(seconds)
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
            case TrialError.sharedStream: reason = "Moonlight needs a workspace of its own during import."
            case TrialError.busy: reason = "A window manager session already owns this desktop."
            case TrialError.writerCrash: reason = "Writer crashed. Open Halcyon WM or run tools/wm.sh relaunch."
            case TrialError.disabled: reason = "AeroSpace must be in main mode before a one-time import."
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
            defer { try? lock.release() }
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

    @MainActor static func eligible(resuming order: Commission? = nil) throws {
        guard !IsSecureEventInputEnabled(),
              NSEvent.pressedMouseButtons == 0,
              NSEvent.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
              let session = CGSessionCopyCurrentDictionary() as? [String: Any],
              session[kCGSessionOnConsoleKey as String] as? Bool == true,
              session["CGSSessionScreenIsLocked"] as? Bool != true,
              let front = NSWorkspace.shared.frontmostApplication, !front.isTerminated else {
            throw TrialError.unsafeSession
        }
        let role = ForegroundGuard(front.bundleIdentifier)
        if role == .stream, let order,
           role.canRejoin(order, nativeOnly: IndependentStart.absent, checkpoint: LoginWM.hasCheckpoint()) {
            return
        }
        if let issue = role.refusal() { throw issue }
    }
}
