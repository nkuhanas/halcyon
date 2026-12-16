import OwnerDesktop

/// The platform may acknowledge the AX request before updating the window
/// list, or fail to reply even when both update. Only fresh, matching evidence
/// on the same lifetime can settle it. No retry of the effect is available.
package enum FrameSettlement {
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
