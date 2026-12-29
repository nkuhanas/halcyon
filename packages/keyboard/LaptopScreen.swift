/// Decides when the built-in screen is off, so that opening the lid does not change the desktop. Never without another
/// display, and never in a loop with something that keeps turning it on.
package struct LaptopScreen: Sendable, Equatable {
    package enum Step: Sendable, Equatable { case none, turnOff, turnOn, lookAgain, giveUp }

    package private(set) var off = false
    private var alone: UInt64?
    private var tries: [UInt64] = []
    /// Displays can take a few seconds to come back after sleep.
    package static let patience: UInt64 = 6_000_000_000
    private static let window: UInt64 = 30_000_000_000

    package init() {}

    /// The chord. With the lid closed, the screen is kept off when it opens. Nil means refused.
    package mutating func press(laptop: Bool, others: Int, at now: UInt64) -> Step? {
        guard !off else { release(); return .turnOn }
        guard others > 0 else { return nil }
        (off, alone, tries) = (true, nil, laptop ? [now] : [])
        return laptop ? .turnOff : Step.none
    }

    /// The displays changed, or it is time to look again.
    package mutating func observe(laptop: Bool, others: Int, at now: UInt64) -> Step {
        guard off else { return .none }
        guard others > 0 else {
            let since = alone ?? now
            alone = since
            guard now - since >= Self.patience else { return .lookAgain }
            release()
            return .turnOn
        }
        alone = nil
        guard laptop else { return .none }
        tries = tries.filter { now - $0 < Self.window }
        guard tries.count < 3 else { release(); return .giveUp }
        tries.append(now)
        return .turnOff
    }

    package mutating func release() { (off, alone, tries) = (false, nil, []) }
}
