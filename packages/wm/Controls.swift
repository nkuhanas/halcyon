import DesktopCore
import WindowPlanner

// The physical positions and application exceptions remain in Karabiner.
// These are exclusively the existing private F13–F20 emissions.
package enum Destination: String, Sendable { case ghostty, yazi, firefox, obsidian }

package enum Command: Equatable, Sendable {
    case workspace(Int), send(Int), move(Side), focus(Side)
    case solo, fullscreen, float, close, launch(Destination)

    package var route: String {
        switch self {
        case .workspace(let n): "workspace.\(n)"
        case .send(let n): "send.\(n)"
        case .focus(let side): "focus.\(side.rawValue)"
        case .move(let side): "move.\(side.rawValue)"
        case .solo: "window.solo"
        case .fullscreen: "window.fullscreen"
        case .float: "window.float"
        case .close: "window.close"
        case .launch(let destination): "app.\(destination.rawValue)"
        }
    }

    package static func chord(_ number: Int) -> Self? {
        let sides: [Side] = [.left, .down, .up, .right]
        switch number {
        case 0: return .close
        case 1...9: return .workspace(number)
        case 10...18: return .send(number - 9)
        case 19...22: return .focus(sides[number - 19])
        case 23...26: return .move(sides[number - 23])
        case 31: return .fullscreen
        case 32: return .float
        case 33: return .launch(.ghostty)
        case 34: return .launch(.yazi)
        case 35: return .launch(.firefox)
        case 36: return .launch(.obsidian)
        case 37...45: return .workspace(number - 26)
        case 46...54: return .send(number - 35)
        case 57: return .workspace(10)
        case 58: return .send(10)
        case 59: return .workspace(20)
        case 60: return .send(20)
        case 62: return .solo
        default: return nil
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
    package init(_ selected: ManagedWindow?, activation: UInt64) {
        self.selected = selected
        self.activation = activation
    }
    package func permits(_ command: Command, focused: ManagedWindow?, activation: UInt64) -> Bool {
        switch command {
        case .workspace: return true
        case .launch: return activation == self.activation && focused == selected
        default: return activation == self.activation && selected != nil && selected == focused
        }
    }
}
