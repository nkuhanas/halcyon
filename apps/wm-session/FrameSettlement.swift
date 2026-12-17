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
                // A taller app can be constrained against the OS top
                // inset, which need not match our rail. Observe its
                // landing and shrink before deciding on a final move.
                if from.height > panel.work.height { return [.stage(moved), .size, .position] }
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

    // When crossing onto a shorter screen, the app may reduce its
    // height to the physical lower edge and align to the system inset.
    // This is only a stage. It can never commit the requested placement.
    private static func reached(_ stage: Rect, target: Rect, observed: Rect, screens: [Screen]) -> Bool {
        guard observed.valid else { return false }
        if stage.matches(observed) { return true }
        guard let panel = screens.first(where: { target.intersection($0.work) == target.width * target.height }),
              stage.height > panel.work.height, stage.x == target.x, stage.y == target.y,
              observed.x == target.x, observed.y >= panel.bounds.y, observed.y <= target.y,
              observed.bottom == panel.work.bottom, observed.height <= stage.height, observed.width <= stage.width,
              observed.width == stage.width || observed.width == panel.work.width || observed.width == target.width
        else { return false }
        return screens.allSatisfy { $0.panel.id == panel.panel.id || $0.bounds.intersection(observed) == 0 }
    }

    // Describe the last staged setter, including when its reply was
    // interrupted. Progress alone is never evidence of a landed effect.
    package enum Progress {
        case moved(Rect)
        case resized(at: Rect)

        package func matches(_ frame: Rect, for request: PlacementRequest, screens: [Screen]) -> Bool {
            guard request.visible else { return false }
            switch self {
            case .moved(let stage):
                return reached(stage, target: request.desired, observed: frame, screens: screens)
            case .resized(let origin):
                return request.desired.offset(x: origin.x, y: origin.y).matches(frame)
            }
        }
    }

    package static func intermediate(_ request: PlacementRequest, observed: Rect, screens: [Screen],
                                     progress: Progress? = nil) -> Bool {
        let before = request.expected
        if let progress {
            if progress.matches(observed, for: request, screens: screens) { return true }
            // A refused shrink may have left the preceding witnessed
            // stage intact. This permits parking, never a second shrink.
            if case .resized(let origin) = progress, origin.matches(observed) { return true }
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
        write: (Step) throws -> Void, observe: () throws -> Rect, progress: inout Progress?
    ) throws {
        let target = request.desired
        var staged: Rect?
        let work: [Step]
        if let progress {
            // The same destination arrived during a staged reveal. Two
            // fresh cuts confirmed the previous step. Recheck at the writer.
            guard !stream, progress.matches(current, for: request, screens: screens) else { throw WMFailure.drift }
            staged = current
            switch progress {
            case .moved: work = [.size, .position]
            case .resized: work = [.position]
            }
        } else {
            work = steps(from: current, to: target, stream: stream, revealingOn: request.visible ? screens : [])
        }
        for step in work {
            let checkpoint: ((Rect) -> Bool)?
            switch step {
            case .stage(let frame):
                checkpoint = { observed in
                    guard reached(frame, target: target, observed: observed, screens: screens) else { return false }
                    staged = observed
                    return true
                }
            case .size:
                if let origin = staged {
                    let shrunk = target.offset(x: origin.x, y: origin.y)
                    checkpoint = { observed in
                        guard shrunk.matches(observed) || request.verified(observed, screens: screens) else { return false }
                        staged = observed
                        return true
                    }
                } else { checkpoint = nil }
            case .position:
                checkpoint = nil
            }
            _ = try submit(request, step: step, screens: screens, now: now, wait: wait, check: check, once: {
                let submitted: Progress?
                switch step {
                case .stage(let frame): submitted = .moved(frame)
                case .size: submitted = staged.map { .resized(at: $0) }
                case .position: submitted = nil
                }
                do { try write(step) }
                catch PlatformReply.timedOut {
                    progress = submitted
                    throw PlatformReply.timedOut
                }
                progress = submitted
            }, observe: observe, checkpoint: checkpoint)
            // Some clients restore the intended origin themselves. Only
            // move again when the confirmed shrink kept the stage origin.
            if let staged, request.verified(staged, screens: screens) {
                progress = nil
                return
            }
        }
    }

    package static func submit(
        _ request: PlacementRequest, step: Step, screens: [Screen], now: () -> UInt64, wait: (UInt32) -> Void,
        check: () throws -> Void, once: () throws -> Void, observe: () throws -> Rect,
        checkpoint: ((Rect) -> Bool)? = nil
    ) throws -> Bool {
        try check()
        var timedOut = false
        do { try once() }
        catch PlatformReply.timedOut { timedOut = true }
        guard timedOut || checkpoint != nil else { return false }
        do {
            try read(submitted: timedOut, now: now, wait: wait, check: check) {
                let frame = try observe()
                guard checkpoint?(frame) ?? confirms(step, request: request, observed: frame, screens: screens)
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
