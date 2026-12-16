import OwnerDesktop
import WindowSession

private final class ReturnFixture: ReturnWindow {
    enum Behavior { case original, immediate, delayed, torn, ignored, missing, rejected, reused }
    let snapshot = Rect(-1920, -66, 960, 1046)
    let shifted = Rect(12, 50, 300, 440)
    let behavior: Behavior
    private(set) var writes = 0
    private(set) var reads = 0
    init(_ behavior: Behavior) { self.behavior = behavior }

    func readForReturn() throws -> Rect {
        reads += 1
        if behavior == .original { return snapshot }
        if behavior == .missing { throw WMFailure.missingWindow }
        if writes == 0 { return shifted }
        if behavior == .reused { throw WMFailure.identityChanged }
        if behavior == .ignored || (behavior == .delayed && reads < 5) { return shifted }
        if behavior == .torn && reads < 4 { throw WMFailure.noReadback }
        return snapshot
    }

    func setFrame(from: Rect, to: Rect, check: () throws -> Void) throws {
        precondition(from == shifted && to == snapshot)
        try check()
        writes += 1
        if behavior == .rejected { throw WMFailure.noReadback }
    }
}

func failedCleanup() -> ReturnReport {
    var time: UInt64 = 0
    return ReturnReport.restore([ReturnFixture(.ignored)], until: 750_000_000, now: { time },
                                pause: { time += 4_000_000 }, authorize: { _ in })
}

func checkRestoration() throws {
    let targets = [ReturnFixture(.delayed), ReturnFixture(.torn), ReturnFixture(.original), ReturnFixture(.immediate)]
    var tick: UInt64 = 0
    let settled = ReturnReport.restore(targets, until: 750_000_000, now: { tick }, pause: {
        // The first unsettled sibling never delays a later window's return.
        check(targets.map(\.writes) == [1, 1, 0, 1])
        tick += 4_000_000
    }, authorize: { _ in })
    check(settled.complete && settled.targets == 4 && settled.verified == 4)
    check(settled.settledLate == 2 && settled.elapsedMS == 12 && settled.firstIssue == nil)
    check(targets.map(\.reads) == [5, 4, 1, 2])

    let cases: [(ReturnFixture.Behavior, ReturnReport.Issue)] = [
        (.ignored, .geometry), (.missing, .identity), (.reused, .identity), (.rejected, .write)
    ]
    for (behavior, issue) in cases {
        tick = 0
        let target = ReturnFixture(behavior)
        let report = ReturnReport.restore([target], until: 750_000_000, now: { tick },
                                          pause: { tick += 4_000_000 }, authorize: { _ in })
        check(!report.complete && report.firstIssue == issue && report.verified == 0)
        check(target.writes == (behavior == .missing ? 0 : 1))
        check(report.elapsedMS == (behavior == .ignored ? 180 : 0))
        let terminal = WriterReceipt(writes: 17, frames: 6, stream: true, cleanup: report)
        check(terminal.issue == .incompleteReturn && terminal.frames == 6)
    }
    for revoke in [false, true] {
        tick = 0
        let target = ReturnFixture(.delayed)
        let bounded = ReturnReport.restore([target], until: revoke ? 100_000_000 : 4_000_000, now: { tick },
                                          pause: { tick += 4_000_000 }, authorize: { _ in
            if revoke && tick > 0 { throw TrialError.lost }
        })
        check(bounded.firstIssue == (revoke ? .authority : .deadline))
        check(target.writes == 1 && target.reads == 2 && !bounded.complete)
    }
    let interrupted = WriterReceipt(writes: 3, frames: 1, interrupted: true, cleanup: settled)
    check(interrupted.issue == .interruptedLayout)
    check(WriterReceipt(writes: 0, frames: 0).issue == .unverified)
    check(WriterReceipt(writes: 1, frames: 1, cleanup: settled, failure: .lost).issue == .lost)
    print("PASS · delayed and torn returns, no write replay, expiry, revocation and unresolved outcomes")
}
