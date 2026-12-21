import AppKit
import DesktopProfile
import Carbon
import BarChild
import DesktopCore
import Foundation
import OwnerDesktop

package enum WindowSession {
    private static let usage = "halcyon-wm status"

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
                guard let snapshot = ProfileSnapshot.installed else { throw TrialError.incompatible }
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
                catch TrialError.remoteInput, TrialError.unsafeSession, TrialError.heldInput, TrialError.secureEntry { return EX_TEMPFAIL }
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
            print(usage)
            return args == ["help"] ? 0 : 64
        } catch {
            if args == ["--controller"] {
                try? Wire.report(.failed(error as? TrialError ?? .controller))
                return 1
            }
            let reason: String
            switch error {
            case TrialError.unsafeSession: reason = "Use an unlocked local desktop."
            case TrialError.heldInput: reason = "Release the held keys and mouse buttons."
            case TrialError.secureEntry: reason = "Finish the password entry first."
            case TrialError.access: reason = "Accessibility unavailable in this launch context. No permission was requested."
            case TrialError.remoteInput: reason = "Start Halcyon WM from a local app. You can return to Moonlight once it is active."
            case TrialError.busy: reason = "A window manager session already owns this desktop."
            case TrialError.writerCrash: reason = "Writer crashed. Open Halcyon WM or run tools/wm.sh relaunch."
            case TrialError.reusedWindow: reason = "A window identity was reused. The replacement was left alone."
            case TrialError.unconfirmedClose: reason = "The app did not confirm a close. The request was not repeated."
            case TrialError.unsettledWindow: reason = "WindowServer and Accessibility did not agree on a closing window."
            case TrialError.inventory: reason = "Window evidence changed or is incomplete."
            case TrialError.topology: reason = "Need a stable, unlocked desktop with no more independent displays than workspace banks."
            case TrialError.incompatible: reason = "The installed profile does not match this build."
            case TrialError.timeout: reason = "Timed out waiting for a response. Check tools/wm.sh status."
            case TrialError.cancelled: reason = "Cancelled before the session started."
            case TrialError.lost: reason = "Lost the writer lease. Check tools/wm.sh status."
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

    /// Secure entry or a pressed mouse button. Both end by themselves, and both are read live, not from delivered events.
    static var inputHeld: TrialError? {
        if IsSecureEventInputEnabled() { return .secureEntry }
        return NSEvent.pressedMouseButtons == 0 ? nil : .heldInput
    }

    @MainActor static func eligible(resuming: Bool = false) throws {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any],
              session[kCGSessionOnConsoleKey as String] as? Bool == true,
              session["CGSSessionScreenIsLocked"] as? Bool != true,
              let front = NSWorkspace.shared.frontmostApplication, !front.isTerminated else {
            throw TrialError.unsafeSession
        }
        if let held = inputHeld { throw held }
        // Input delivers whole actions, so a modifier held for the next one never delays a restart.
        guard resuming || NSEvent.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else {
            throw TrialError.heldInput
        }
        let role = ForegroundGuard(front.bundleIdentifier)
        if resuming, role.canRejoin(checkpoint: LoginWM.hasCheckpoint()) { return }
        if let issue = role.refusal() { throw issue }
    }
}
