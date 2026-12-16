import OwnerDesktop

// Same lifetime and AX element throughout. There is deliberately no lookup
// by title, PID or current focus and no way to admit a new target here.
package protocol ReturnWindow: AnyObject {
    var snapshot: Rect { get }
    func readForReturn() throws -> Rect
    func setFrame(from: Rect, to: Rect, check: () throws -> Void) throws
}

extension NativeWindow: ReturnWindow {
    func readForReturn() throws -> Rect { try read(ServerCut(single: number)) }
}

// Bounded, content-free evidence for the interval *before* AeroSpace
// resumes. Later matches under the incumbent cannot certify this interval.
package struct ReturnReport: Codable, Sendable, Equatable {
    package enum Issue: String, Codable, Sendable {
        case authority, identity, unreadable, write, geometry, deadline
    }

    package private(set) var targets = 0
    package private(set) var verified = 0
    package private(set) var settledLate = 0
    package private(set) var elapsedMS: UInt64 = 0
    package private(set) var firstIssue: Issue?
    package init() {}

    package var complete: Bool { firstIssue == nil && verified == targets }

    private mutating func record(_ issue: Issue) {
        if firstIssue == nil { firstIssue = issue }
    }

    // Attempt each compensation at most once. A successful AX call does
    // not imply WindowServer has caught up. Drain the other writes first,
    // then re-observe unsettled targets together under one shared deadline.
    package static func restore<W: ReturnWindow>(
        _ windows: [W], until deadline: UInt64, now: () -> UInt64,
        pause: () -> Void, authorize: (W) throws -> Void
    ) -> Self {
        let start = now()
        var result = Self()
        result.targets = windows.count
        var pending: [(W, Issue)] = []
        func check(_ item: W) throws {
            guard now() < deadline else { throw TrialError.timeout }
            try authorize(item)
        }
        func blocked(_ error: Error, fallback: Issue) -> Issue {
            if now() >= deadline { return .deadline }
            if let error = error as? TrialError {
                switch error {
                case .inventory, .access: return .unreadable
                case .reusedWindow: return .identity
                default: return .authority
                }
            }
            if let issue = error as? WMFailure, issue == .identityChanged || issue == .missingWindow { return .identity }
            return fallback
        }

        func verify(_ item: W, late: Bool) {
            do {
                try check(item)
                let observed = try item.readForReturn()
                try check(item)
                if observed.matches(item.snapshot) {
                    result.verified += 1
                    if late { result.settledLate += 1 }
                } else { pending.append((item, .geometry)) }
            } catch WMFailure.noReadback {
                pending.append((item, .unreadable))
            } catch { result.record(blocked(error, fallback: .unreadable)) }
        }

        for window in windows {
            var stage = Issue.unreadable
            do {
                try check(window)
                let before = try window.readForReturn()
                try check(window)
                if before.matches(window.snapshot) {
                    result.verified += 1
                    continue
                }
                stage = .write
                try window.setFrame(from: before, to: window.snapshot) { try check(window) }
                verify(window, late: false)
            } catch { result.record(blocked(error, fallback: stage)) }
        }

        // At most 180 ms of additional readback, never an extension of
        // the original cleanup authority, even if a peer stops responding.
        let startReadback = now()
        readbacks: for _ in 0..<45 {
            guard !pending.isEmpty, now() < deadline, now() - startReadback < 180 * Clock.ms else { break }
            pause()
            let batch = pending
            pending = []
            for (item, issue) in batch {
                guard now() - startReadback < 180 * Clock.ms else {
                    result.record(now() >= deadline ? .deadline : issue)
                    break readbacks
                }
                verify(item, late: true)
            }
        }
        if let (_, issue) = pending.first { result.record(now() >= deadline ? .deadline : issue) }
        result.elapsedMS = (now() - start) / Clock.ms
        return result
    }
}
