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

    package enum Step: Equatable, Sendable {
        case size, position
        case stage(Rect)
    }

    // Some applications refuse to shrink entirely away from a display.
    // A full-width window parked at the left edge cannot resize there.
    // Move to the nearest origin that fits its old AND final dimensions
    // on the destination, never through an adjacent screen.
    private static func stage(from: Rect, to: Rect, on screens: [Screen]) -> Rect? {
        guard Screen.parked(from, on: screens),
              let panel = screens.first(where: { $0.work.intersection(to) == to.width * to.height }),
              from.width <= panel.work.width, from.height <= panel.work.height else { return nil }
        let at = from.offset(x: min(to.x, panel.work.right - from.width),
                             y: min(to.y, panel.work.bottom - from.height))
        guard at.x != to.x || at.y != to.y else { return nil }
        return at
    }

    package static func steps(from: Rect, to: Rect, stream: Bool,
                              revealingOn screens: [Screen] = []) -> [Step] {
        var result = [Step]()
        let moved = from.offset(x: to.x, y: to.y)
        let resize = needsResize(from, to, stream: stream) && !Screen.clippedAtEdge(moved, target: to, on: screens)
        // A left-edge park on a large display can lose its last visible
        // column if shrunk in place. Reveal first when the old size fits
        // or only overflows into empty space beyond the smaller display.
        if resize && Screen.parked(from, on: screens), let panel = screens.first(where: {
            $0.work.intersection(to) == to.width * to.height
        }) {
            if moved.intersection(panel.work) == moved.width * moved.height { return [.position, .size] }
            let shrunk = to.offset(x: from.x, y: from.y)
            if !stream, from.width > panel.work.width || from.height > panel.work.height,
               screens.allSatisfy({ shrunk.intersection($0.bounds) == 0 &&
                   ($0.panel.id == panel.panel.id || moved.intersection($0.bounds) == 0) }) {
                return [.position, .size]
            }
        }
        if resize, !stream, let at = stage(from: from, to: to, on: screens) {
            return [.stage(at), .size, .position]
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
        case .stage(let rect):
            return rect.matches(observed)
        case .size:
            return abs(observed.width - target.width) <= 1 && abs(observed.height - target.height) <= 1
        case .position:
            if request.visible {
                return abs(observed.x - target.x) <= 1 && abs(observed.y - target.y) <= 1
            }
            return Screen.confirmsPark(observed, target: target, on: screens)
        }
    }

    package static func intermediate(_ request: PlacementRequest, observed: Rect, screens: [Screen]) -> Bool {
        let before = request.expected
        if request.visible, let at = stage(from: before, to: request.desired, on: screens),
           at.matches(observed) || request.desired.offset(x: at.x, y: at.y).matches(observed) {
            return true
        }
        let sameOrigin = abs(observed.x - before.x) <= 1 && abs(observed.y - before.y) <= 1
        let sameSize = abs(observed.width - before.width) <= 1 && abs(observed.height - before.height) <= 1
        return sameOrigin && confirms(.size, request: request, observed: observed, screens: screens)
            || sameSize && confirms(.position, request: request, observed: observed, screens: screens)
    }

    // The old frame may span a whole panel. Observe the intermediate
    // move and shrink before its final position could expose another
    // display. Ordinary switches keep their single final census.
    package static func place(
        _ request: PlacementRequest, from current: Rect, stream: Bool, screens: [Screen],
        now: () -> UInt64, wait: (UInt32) -> Void, check: () throws -> Void,
        write: (Step) throws -> Void, observe: () throws -> Rect
    ) throws {
        var staging: Rect?
        for step in steps(from: current, to: request.desired, stream: stream,
                          revealingOn: request.visible ? screens : []) {
            let checkpoint: Rect?
            switch step {
            case .stage(let frame):
                staging = frame
                checkpoint = frame
            case .size:
                checkpoint = staging.map { request.desired.offset(x: $0.x, y: $0.y) }
            case .position:
                checkpoint = nil
            }
            _ = try submit(request, step: step, screens: screens, now: now, wait: wait, check: check,
                           once: { try write(step) }, observe: observe, checkpoint: checkpoint)
        }
    }

    package static func submit(
        _ request: PlacementRequest, step: Step, screens: [Screen], now: () -> UInt64, wait: (UInt32) -> Void,
        check: () throws -> Void, once: () throws -> Void, observe: () throws -> Rect,
        checkpoint: Rect? = nil
    ) throws -> Bool {
        try check()
        var timedOut = false
        do { try once() }
        catch PlatformReply.timedOut { timedOut = true }
        guard timedOut || checkpoint != nil else { return false }
        do {
            try read(submitted: timedOut, now: now, wait: wait, check: check) {
                let frame = try observe()
                guard checkpoint?.matches(frame) ?? confirms(step, request: request, observed: frame, screens: screens)
                else { throw WMFailure.noReadback }
            }
        } catch WMFailure.noReadback {
            if timedOut { throw TrialError.writeTimeout }
            throw step == .size ? TrialError.sizeMismatch : TrialError.originMismatch
        }
        return timedOut
    }
}

package enum PlatformReply: Error { case timedOut }
