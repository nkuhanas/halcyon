// All measurements use the controller's monotonic clock. Only relative,
// aggregated durations leave the worker. A sample never identifies the
// app, workspace, window, command arguments or input contents.
package struct TilingCosts: Equatable, Codable, Sendable {
    package let splits, removals, retiredWindows, omitted: Int
    package let receiptToLaunchNS, launchToCallbackNS, launchToCandidateNS: Ranges?
    package let candidateToMatchNS, matchToSubmitNS: Ranges?
    package let candidateToSubmitNS, planNS, submitToVerifiedNS: Ranges?
    package let candidateToVerifiedNS, receiptToVerifiedNS, missingToReflowNS: Ranges?
}

package struct TilingTimings {
    private struct Split {
        let before, callback, candidate, match, prepare, dispatch, plan, effect, tile, total: UInt64
    }
    private var current: (received: UInt64, sent: UInt64, callback: UInt64?)?
    private var samples: [Split] = []
    private var removals: [UInt64] = []
    private var omitted = 0
    private var retiredWindows = 0
    package init() {}

    package mutating func requested(received: UInt64, sent: UInt64) { current = (received, sent, nil) }
    package mutating func started(at tick: UInt64) { current?.callback = tick }

    package mutating func split(firstSeen: UInt64, matched: UInt64, submitted: UInt64?, plan: UInt64, verified: UInt64) {
        defer { current = nil }
        guard let (received, sent, completion) = current, let completion, let submitted, samples.count < 2048,
              received <= sent, sent <= completion, sent <= firstSeen,
              max(firstSeen, completion) <= matched, matched <= submitted, submitted <= verified else {
            omitted += 1
            return
        }
        samples.append(Split(before: sent - received, callback: completion - sent, candidate: firstSeen - sent,
                             match: matched - firstSeen, prepare: submitted - matched,
                             dispatch: submitted - firstSeen, plan: plan, effect: verified - submitted,
                             tile: verified - firstSeen, total: verified - received))
    }

    package mutating func removed(missing: UInt64, verified: UInt64, count: Int = 1, changed: Bool = true) {
        retiredWindows += count
        guard changed else { return }
        guard removals.count < 2048, missing <= verified else { omitted += 1; return }
        removals.append(verified - missing)
    }

    package var report: TilingCosts? {
        guard !samples.isEmpty || retiredWindows > 0 || omitted > 0 else { return nil }
        func range(_ key: KeyPath<Split, UInt64>) -> Ranges? {
            samples.isEmpty ? nil : Ranges(samples.map { $0[keyPath: key] })
        }
        return TilingCosts(splits: samples.count, removals: removals.count, retiredWindows: retiredWindows,
                           omitted: omitted,
                           receiptToLaunchNS: range(\.before), launchToCallbackNS: range(\.callback),
                           launchToCandidateNS: range(\.candidate),
                           candidateToMatchNS: range(\.match), matchToSubmitNS: range(\.prepare),
                           candidateToSubmitNS: range(\.dispatch),
                           planNS: range(\.plan), submitToVerifiedNS: range(\.effect),
                           candidateToVerifiedNS: range(\.tile), receiptToVerifiedNS: range(\.total),
                           missingToReflowNS: removals.isEmpty ? nil : Ranges(removals))
    }
}
