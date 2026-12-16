import AppKit
import DesktopCore
import OwnerDesktop
import WindowPlanner

/// Mapping uses the whole physical display in global top-left *points*.
/// The planner sample is in the backing units of its own source display.
/// Neither the rail inset nor the other display's backing scale shifts it.
package struct WorkspaceCursor: Sendable {
    package enum Result: Sendable { case matched, unconfirmed, withheld }
    let sequence: UInt64
    private let origin: PointerSample
    private let destination: DisplayID
    private let scale: Int
    package let x, y: Int

    package init?(_ sample: Sample, committed desk: OwnerDesk) {
        guard let slot = sample.destination, slot == desk.selected, let point = sample.pointer,
              let source = desk.screens.first(where: { $0.panel.id == point.display }),
              let target = desk.screens.first(where: { desk.layout.visible[$0.panel.id] == desk.layout.selected }),
              target.panel.id != source.panel.id, target.panel.number != source.panel.number,
              source.bounds.intersection(target.bounds) == 0 else { return nil }
        let a = source.bounds, b = target.bounds, factor = source.panel.scale
        guard (a.x * factor ..< a.right * factor).contains(point.x),
              (a.y * factor ..< a.bottom * factor).contains(point.y) else { return nil }

        // Round to the closest global point, keeping the far edge exclusive.
        func axis(_ offset: Int, _ span: Int, _ length: Int) -> Int {
            min(length - 1, (offset * length + span / 2) / span)
        }
        x = b.x + axis(point.x - a.x * factor, a.width * factor, b.width)
        y = b.y + axis(point.y - a.y * factor, a.height * factor, b.height)
        sequence = sample.sequence
        origin = point
        destination = target.panel.id
        scale = target.panel.scale
    }

    /// The sink receives only the computed position. No event generation,
    /// synthetic button press, focus policy or delayed retry on a miss.
    package func submit(latest: UInt64, allowed: UInt64?, local: Bool, buttons: Int, now: UInt64,
                        read: () -> PointerSample?, move: (Int, Int) -> Bool) -> Result {
        guard latest == sequence, allowed == sequence, local, buttons == 0,
              now >= origin.at, now - origin.at < 700 * Clock.ms,
              let current = read(), current.display == origin.display,
              current.x == origin.x, current.y == origin.y else { return .withheld }
        guard move(x, y), let after = read(), after.display == destination,
              after.x == x * scale, after.y == y * scale else { return .unconfirmed }
        return .matched
    }

    @MainActor func commit(latest: UInt64, allowed: UInt64?, topology: DisplayCut) -> Result {
        guard latest == sequence, allowed == sequence, (try? topology.validate()) != nil,
              let app = NSWorkspace.shared.frontmostApplication, !app.isTerminated else { return .withheld }
        return submit(latest: latest, allowed: allowed, local: ForegroundGuard(app.bundleIdentifier) == .local,
                      buttons: NSEvent.pressedMouseButtons, now: Clock.now, read: topology.pointer) { x, y in
            CGWarpMouseCursorPosition(CGPoint(x: x, y: y)) == .success
        }
    }
}
