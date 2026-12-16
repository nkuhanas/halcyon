import DesktopCore
import Foundation

package enum WindowSession {
    @MainActor package static func run(_ args: [String]) -> Int32 {
        if args == ["check"] {
            do {
                let inc = try Incumbent()
                guard try inc.mode() == .enabled else { throw TrialError.disabled }
                let displays = try DisplayCut(session: SessionID(UUID().uuidString))
                let inventory = try Inventory(displays: displays)
                let state = inventory.summary
                let desk = try inventory.proposed(ServerCut())
                print("Read only · AeroSpace enabled · AX available · \(state.displays) displays")
                print("\(state.joined) matched windows · 20 slots · visible \(state.visible) · selected \(desk.selected)")
                print("Publisher age \(state.ageMS) ms · partial coverage · no hotkeys or writes")
                return 0
            } catch {
                print("Check withheld · \(error)")
                return 1
            }
        }
        if args == ["status"] {
            do {
                print("AeroSpace · \(try Incumbent().mode())")
                return 0
            } catch {
                print("Mode unavailable · \(error)")
                return 1
            }
        }
        print("Usage · halcyon-wm status")
        return 64
    }
}
