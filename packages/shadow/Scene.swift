import DesktopCore
import WindowInventory
import WindowPlanner

// Every coordinate in this view is in global, top-left points. Proposed
// rectangles are values for a renderer. There is no execution operation.
package enum ShadowAction: Equatable, Sendable {
    case toggle(WindowID), slot(Int), split(Side), select(WindowID)
    case move(Side), resize(Int), solo, float, clear
}

package enum ShadowPhase: String, Sendable {
    case empty, choosing, proposed, withheld, invalidated
}

package struct ShadowRow: Equatable, Sendable {
    package let id: WindowID
    package let current: PointRect
    package let proposed: PointRect?
    package let changed, floating, masked: Bool
}

package struct ShadowScene: Sendable {
    package let snapshot: InventorySnapshot?
    package let slot: Int
    package let selected: [WindowID]
    package let anchor: WindowID?
    package let rows: [ShadowRow]
    package let phase: ShadowPhase
    package let reason, tree: String
    package let display: DisplayID?
}

extension InventoryIssue {
    package var displayName: String {
        switch self {
        case .permissionDenied: "no Accessibility access"
        case .timedOut: "read timed out"
        case .unresponsive: "app unresponsive"
        case .unsupported: "unsupported source"
        case .limitedNotifications: "AX notifications incomplete. Changes can go unseen between sweeps"
        case .unavailable: "source unavailable"
        case .malformed: "invalid response"
        case .missingBirth: "unknown process lifetime"
        case .processChanged: "process restarted"
        case .ambiguousMatch: "ambiguous match"
        case .ambiguousDisplay: "ambiguous display"
        case .missingDisplay: "display missing"
        case .notOnScreen: "off screen"
        case .visibilityUnknown: "screen order unknown"
        case .opacityUnknown: "opacity unknown"
        case .transparent: "transparent"
        case .minimized: "minimized"
        case .hidden: "hidden"
        case .unsupportedRole: "unsupported window role"
        case .ownProcess: "preview window"
        case .geometry: "invalid frame"
        case .mirrored: "mirrored displays"
        case .incomplete: "partial coverage"
        case .truncated: "inventory limit reached"
        case .sourceGap: "observation gap"
        case .stale: "expired evidence"
        case .invalidated: "source changed"
        case .sleeping: "machine asleep"
        case .inactive: "session inactive"
        case .disconnected: "source disconnected"
        }
    }
}
