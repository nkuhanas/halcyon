import DesktopCore
import WindowPlanner

// The WM receives semantic actions only, from the enrolled Input app, a
// rail click or the launcher. All share the same selection and lifetime checks.
package enum Destination: String, CaseIterable, Sendable { case ghostty, yazi, halcyon, firefox, obsidian }

package enum Command: Equatable, Sendable {
    case workspace(Int), send(Int), move(Side), focus(Side), nudge(Side)
    case solo, fullscreen, float, close, launch(Destination)
    /// Opens the bar's launcher. The WM answers with a window snapshot and never queues it.
    case launcher(windows: Bool)
    /// Launcher requests. Neither has a key route.
    case window(Int, UInt64), open(String), terminal(String)

    /// The workspace an absolute selection addresses.
    package var navigation: Int? {
        switch self {
        case .workspace(let n), .window(let n, _): n
        default: nil
        }
    }

    package var launches: Bool {
        switch self {
        case .launch, .open, .terminal: true
        default: false
        }
    }

    package var route: String {
        switch self {
        case .workspace(let n): "workspace.\(n)"
        case .send(let n): "send.\(n)"
        case .focus(let side): "focus.\(side.rawValue)"
        case .move(let side): "move.\(side.rawValue)"
        case .nudge(let side): "nudge.\(side.rawValue)"
        case .solo: "window.solo"
        case .fullscreen: "window.fullscreen"
        case .float: "window.float"
        case .close: "window.close"
        case .launch(let destination): "app.\(destination.rawValue)"
        case .launcher(let windows): windows ? "launcher.windows" : "launcher.search"
        case .window: "launcher.window"
        case .open: "launcher.open"
        case .terminal: "launcher.terminal"
        }
    }

    // Capability vocabulary. The profile's routes select from it.
    // Unassigned slots cannot receive commands.
    package static let available: [Self] = {
        var result: [Self] = [.solo, .fullscreen, .float, .close]
        for side in [Side.left, .down, .up, .right] {
            result += [.focus(side), .move(side), .nudge(side)]
        }
        result += Destination.allCases.map(Self.launch)
        result += [.launcher(windows: false), .launcher(windows: true)]
        for n in 1...20 { result += [.workspace(n), .send(n)] }
        return result
    }()
    private static let byRoute = Dictionary(uniqueKeysWithValues: available.map { ($0.route, $0) })

    package static func named(_ route: String, slots: Set<Int>) -> Self? {
        guard let command = byRoute[route] else { return nil }
        switch command {
        case .workspace(let n), .send(let n): return slots.contains(n) ? command : nil
        default: return command
        }
    }
}

package enum Slot {
    package static func id(_ n: Int) -> SpaceID { SpaceID("owner.\(n)") }
    package static func number(_ id: SpaceID) -> Int? {
        guard id.rawValue.hasPrefix("owner."), let n = Int(id.rawValue.dropFirst(6)),
              (1...20).contains(n), id == Self.id(n) else { return nil }
        return n
    }
}

// Capture the displayed lifetime when the command enters the queue. A later
// focused window, even in the same app, cannot inherit a close or move.
package struct FocusStamp: Sendable {
    package let selected: ManagedWindow?
    package let activation: UInt64
    /// Picked in the launcher (D56), stamped with the focus from when it opened. Closing the
    /// launcher hands activation back, so activation alone never vetoes the choice.
    package let chosen: Bool
    package init(_ selected: ManagedWindow?, activation: UInt64, chosen: Bool = false) {
        self.selected = selected
        self.activation = activation
        self.chosen = chosen
    }
    package func permits(_ command: Command, focused: ManagedWindow?, activation: UInt64) -> Bool {
        let current = chosen || activation == self.activation
        switch command {
        case .workspace, .window, .launcher: return true
        case .launch, .open, .terminal: return chosen || current && focused == selected
        default: return current && selected != nil && selected == focused
        }
    }
}
