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

    package static func submit(
        _ request: PlacementRequest, screens: [Screen], now: () -> UInt64, wait: (UInt32) -> Void,
        check: () throws -> Void, once: () throws -> Void, observe: () throws -> Rect
    ) throws -> Bool {
        try check()
        do { try once(); return false }
        catch PlatformReply.timedOut {
            do {
                try read(submitted: true, now: now, wait: wait, check: check) {
                    guard try request.verified(observe(), screens: screens) else { throw WMFailure.noReadback }
                }
            } catch WMFailure.noReadback { throw TrialError.writeTimeout }
            return true
        }
    }
}

package enum PlatformReply: Error { case timedOut }
