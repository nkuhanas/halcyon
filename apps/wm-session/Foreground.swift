import AppKit
import OwnerDesktop

// The frontmost app is independent of both tiling membership and keyboard
// ownership. Only the active input provider selects the keyboard side.
// A stream can be new, absent from the inventory, or in local input mode.
package enum ForegroundGuard: Sendable {
    case local, stream, locked

    package init(_ bundle: String?) {
        switch bundle {
        case "com.moonlight-stream.Moonlight": self = .stream
        case "com.apple.loginwindow": self = .locked
        default: self = .local
        }
    }

    static var current: Self { Self(NSWorkspace.shared.frontmostApplication?.bundleIdentifier) }

    // Start the handoff in a local app. Once an interactive session is
    // running, a change of keyboard recipient never revokes the WM lease.
    package func refusal(during mode: TrialKind? = nil) -> TrialError? {
        switch self {
        case .locked: .unsafeSession
        case .stream where mode != .desktop: .remoteInput
        default: nil
        }
    }

    // A running stream must not lock the owner out of the local workspace
    // receiver on native rebind. This only permits a read-only rejoin of a
    // login-local checkpoint. A cold start or vendor import still waits.
    package func canRejoin(_ order: Commission, nativeOnly: Bool, checkpoint: Bool) -> Bool {
        self == .stream && order.valid && order.resident && order.independent && nativeOnly && checkpoint
    }

    package func allows(_ command: Command) -> Bool {
        if case .workspace = command { return self != .locked }
        return self == .local
    }

    // Only a deliberate workspace selection can cross the stream boundary.
    // A pointer sample or late arrival has no such authority.
    package func allowsFocus(onStream: Bool, workspace: Bool) -> Bool {
        self != .locked && (workspace || (self == .local && !onStream))
    }
}
