import OwnerDesktop

/// The platform may acknowledge the AX request before updating the window
/// list, or fail to reply even when both update. Only fresh, matching evidence
/// on the same lifetime can settle it. No retry of the effect is available.
package enum FrameSettlement {
    // A categorical reason is enough for the journal. Never retain coordinates.
    package static func mismatch(_ request: PlacementRequest, actual: Rect, stream: Bool) -> TrialError {
        if stream { return .streamMismatch }
        if !request.visible { return .parkMismatch }
        let target = request.desired
        let origin = abs(target.x - actual.x) > 1 || abs(target.y - actual.y) > 1
        let size = abs(target.width - actual.width) > 1 || abs(target.height - actual.height) > 1
        return origin && size ? .frameMismatch : size ? .sizeMismatch : .originMismatch
    }

    // A borderless stream can keep an extra point at the work-area
    // boundary. If a move alone already satisfies the exact same edge
    // test used at commit, do not ask Qt to reconfigure its video surface.
    package static func needsResize(_ current: Rect, _ to: Rect, stream: Bool) -> Bool {
        if stream && current.offset(x: to.x, y: to.y).matches(to) { return false }
        return current.width != to.width || current.height != to.height
    }

    package static func read<T>(
        submitted: Bool, now: () -> UInt64, wait: (UInt32) -> Void, check: () throws -> Void,
        sample: () throws -> T
    ) throws -> T {
        let limit = now() + (submitted ? 500 : 180) * Clock.ms
        var pause: UInt32 = 4_000
        for _ in 0..<48 {
            try check()
            guard now() < limit else { break }
            do {
                let result = try sample()
                try check()
                guard now() < limit else { break }
                return result
            } catch WMFailure.noReadback {
                try check()
                let at = now()
                guard at < limit, limit - at > UInt64(pause) * 1_000 else { break }
                wait(pause)
                pause = min(16_000, pause + 2_000)
            }
        }
        throw WMFailure.noReadback
    }

    package enum Step: Sendable { case size, position }

    package static func steps(from: Rect, to: Rect, stream: Bool,
                              revealingOn screens: [Screen] = []) -> [Step] {
        var result = [Step]()
        let moved = from.offset(x: to.x, y: to.y)
        let resize = needsResize(from, to, stream: stream) && !Screen.clippedAtEdge(moved, target: to, on: screens)
        // Avoid asking a parked app to clamp its size to an offscreen
        // location. Preserve shrink-first ordering for cross-display moves.
        if resize && Screen.parked(from, on: screens), let panel = screens.first(where: {
            $0.work.intersection(to) == to.width * to.height
        }), moved.intersection(panel.work) == moved.width * moved.height {
            return [.position, .size]
        }
        if resize && (to.width < from.width || to.height < from.height) { result.append(.size) }
        if from.x != to.x || from.y != to.y || resize { result.append(.position) }
        if resize && (to.width > from.width || to.height > from.height) { result.append(.size) }
        return result
    }

    // Only ask for evidence of the attribute actually sent. A timed-out
    // shrink can precede the position message, and a move can precede a
    // grow. Every full frame must still match at the transaction boundary.
    package static func confirms(_ step: Step, request: PlacementRequest,
                                 observed: Rect, screens: [Screen]) -> Bool {
        guard observed.valid else { return false }
        let target = request.desired
        switch step {
        case .size:
            return abs(observed.width - target.width) <= 1 && abs(observed.height - target.height) <= 1
        case .position:
            if request.visible {
                return abs(observed.x - target.x) <= 1 && abs(observed.y - target.y) <= 1
            }
            return abs(observed.x - target.x) <= 1 && abs(observed.y - target.y) <= 63
                && Screen.parked(observed, on: screens)
        }
    }

    package static func intermediate(_ request: PlacementRequest, observed: Rect, screens: [Screen]) -> Bool {
        let before = request.expected
        let sameOrigin = abs(observed.x - before.x) <= 1 && abs(observed.y - before.y) <= 1
        let sameSize = abs(observed.width - before.width) <= 1 && abs(observed.height - before.height) <= 1
        return sameOrigin && confirms(.size, request: request, observed: observed, screens: screens)
            || sameSize && confirms(.position, request: request, observed: observed, screens: screens)
    }

    package static func submit(
        _ request: PlacementRequest, step: Step, screens: [Screen], now: () -> UInt64, wait: (UInt32) -> Void,
        check: () throws -> Void, once: () throws -> Void, observe: () throws -> Rect
    ) throws -> Bool {
        try check()
        do { try once(); return false }
        catch PlatformReply.timedOut {
            do {
                try read(submitted: true, now: now, wait: wait, check: check) {
                    guard try confirms(step, request: request, observed: observe(), screens: screens) else {
                        throw WMFailure.noReadback
                    }
                }
            } catch WMFailure.noReadback { throw TrialError.writeTimeout }
            return true
        }
    }
}

package enum PlatformReply: Error { case timedOut }
