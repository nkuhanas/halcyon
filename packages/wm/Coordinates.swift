import DesktopCore
import WindowPlanner

// AX and WindowServer use global top-left points. BSP cuts are in per-panel
// backing pixels. Round both shared edges, never origin and length separately.
package struct Rect: Hashable, Sendable {
    package let x, y, width, height: Int
    package init(_ x: Int, _ y: Int, _ width: Int, _ height: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
    package var valid: Bool {
        (-1_000_000...1_000_000).contains(x) && (-1_000_000...1_000_000).contains(y)
            && (1...100_000).contains(width) && (1...100_000).contains(height)
    }
    package var right: Int { x + width }
    package var bottom: Int { y + height }
    package func offset(x: Int, y: Int) -> Self { Self(x, y, width, height) }
    package func intersection(_ b: Self) -> Int {
        max(0, min(right, b.right) - max(x, b.x)) * max(0, min(bottom, b.bottom) - max(y, b.y))
    }
    package func matches(_ b: Self, tolerance: Int = 1) -> Bool {
        abs(x - b.x) <= tolerance && abs(y - b.y) <= tolerance
            && abs(right - b.right) <= tolerance && abs(bottom - b.bottom) <= tolerance
    }
}

package struct Screen: Equatable, Sendable {
    package let panel: Panel
    package let bounds: Rect
    package let work: Rect

    package init(id: DisplayID, number: UInt32, builtIn: Bool, main: Bool,
                 scale: Int, bounds: Rect, work: Rect) throws {
        guard bounds.valid, work.valid, (1...4).contains(scale),
              bounds.intersection(work) == work.width * work.height else { throw WMFailure.display }
        self.bounds = bounds
        self.work = work
        panel = Panel(id: id, number: UInt64(number), model: "display.\(number)", builtIn: builtIn, main: main,
                      scale: scale, usable: PixelRect(work.x * scale, work.y * scale,
                                                     work.width * scale, work.height * scale))
    }

    package func points(_ r: PixelRect) -> Rect {
        func point(_ p: Int) -> Int {
            // Floor, including negatives, after adding half a pixel span.
            let adj = p + panel.scale / 2
            return adj / panel.scale - (adj % panel.scale < 0 ? 1 : 0)
        }
        let x = point(r.x), y = point(r.y)
        return Rect(x, y, point(r.x + r.width) - x, point(r.y + r.height) - y)
    }

    // A single edge point is intentional. Test the proposed and the *actual*
    // intersection against all monitors, including negative origins.
    package func park(_ r: Rect, avoiding displays: [Screen]) throws -> Rect {
        let corners = [bounds.right - 1, bounds.x - r.width + 1]
        for x in corners {
            let candidate = r.offset(x: x, y: bounds.bottom - 1)
            if Self.parked(candidate, on: displays) { return candidate }
        }
        throw WMFailure.noCorner
    }

    package static func parked(_ frame: Rect, on displays: [Screen]) -> Bool {
        !displays.isEmpty && displays.allSatisfy { frame.intersection($0.bounds) <= 1 }
    }
}

package enum WMFailure: String, Error, Sendable {
    case display, noCorner, missingWindow, ambiguous, stale, unsupported, noTarget, noReadback
    case drift, capacity, revoked, refused, focusChanged, identityChanged, leaseLost, incomplete
}
