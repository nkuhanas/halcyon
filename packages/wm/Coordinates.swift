import DesktopCore
import WindowPlanner

// AX and WindowServer use global top-left points. BSP cuts are in per-panel
// backing pixels. Round both shared edges, never origin and length separately.
package struct Rect: Hashable, Codable, Sendable {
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

    // An interrupted park can leave one column at the corner but
    // a different vertical offset. That is neither a verified park
    // nor a frame we should offer as a visible position.
    func presents(_ r: Rect) -> Bool {
        min(work.right, r.right) - max(work.x, r.x) > 1 &&
            min(work.bottom, r.bottom) - max(work.y, r.y) > 1
    }

    // Some windows keep a one- or two-point excess height from an earlier
    // layout. Only the outer edge can absorb it. Never
    // consume another tile, the top rail, or an adjacent display.
    package static func clippedAtEdge(_ frame: Rect, target: Rect, on screens: [Screen]) -> Bool {
        guard frame.valid, target.valid, frame.x == target.x, frame.y == target.y,
              (0...2).contains(frame.width - target.width),
              (0...2).contains(frame.height - target.height),
              let screen = screens.first(where: { target.intersection($0.work) == target.width * target.height }),
              min(frame.right, screen.bounds.right) == target.right,
              min(frame.bottom, screen.bounds.bottom) == target.bottom,
              screens.allSatisfy({ $0.panel.id == screen.panel.id || $0.bounds.intersection(frame) == 0 })
        else { return false }
        return true
    }

    // A title bar with a toolbar can leave 66 points at the corner.
    // Permit a bounded vertical clamp only. Never accept another column,
    // a second display or a frame that missed the requested corner.
    package static let maxParkedHeight = 72

    package static func confirmsPark(_ frame: Rect, target: Rect, on screens: [Screen]) -> Bool {
        guard frame.valid, target.valid, abs(frame.x - target.x) <= 1,
              abs(frame.y - target.y) < maxParkedHeight,
              parked(frame, on: screens), parked(target, on: screens) else { return false }
        return screens.contains { frame.intersection($0.bounds) > 0 && target.intersection($0.bounds) > 0 }
    }

    package func park(_ r: Rect, avoiding displays: [Screen]) throws -> Rect {
        let corners = [bounds.right - 1, bounds.x - r.width + 1]
        for x in corners {
            let candidate = r.offset(x: x, y: bounds.bottom - 1)
            if Self.parked(candidate, on: displays) { return candidate }
        }
        throw WMFailure.noCorner
    }

    package static func parked(_ frame: Rect, on displays: [Screen]) -> Bool {
        parkingBounds(frame, on: displays) != nil
    }

    // The old corner can disappear when a display disconnects. Keep the
    // bounds that proved a park, never a display number or a placement grant.
    package static func parkingBounds(_ frame: Rect, on displays: [Screen]) -> Rect? {
        guard frame.valid else { return nil }
        var touched: Rect?
        for screen in displays {
            let b = screen.bounds
            if frame.intersection(b) == 0 { continue }
            guard touched == nil, parked(frame, at: b) else { return nil }
            touched = b
        }
        return touched
    }

    package static func parked(_ frame: Rect, at bounds: Rect) -> Bool {
        frame.valid && bounds.valid && frame.y >= bounds.bottom - maxParkedHeight &&
            frame.y < bounds.bottom && frame.bottom > bounds.y &&
            min(frame.right, bounds.right) - max(frame.x, bounds.x) == 1
    }
}

package enum WMFailure: String, Error, Sendable {
    case display, noCorner, missingWindow, ambiguous, stale, unsupported, noTarget, noReadback
    case drift, capacity, revoked, refused, focusChanged, identityChanged, leaseLost, incomplete
}
