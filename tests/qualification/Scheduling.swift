import Darwin
import DesktopCore
import Dispatch
import Foundation
import LocalSystem
import Observer

func balanced(_ q: Accounting, settled: Bool = true) throws {
    try check(q.offered == q.admitted + q.rejected, "offered work unaccounted for")
    try check(q.admitted == q.completed + q.cancelled + q.unresolved, "accepted work lost")
    try check(!settled || (q.unresolved == 0 && q.terminal == 0), "outcomes still held")
}

// The only effect executor in this scenario is a test recorder. No desktop writer.
private struct Recorder {
    var issued: [UInt64] = []
    var superseded = 0
    var unknown = 0
    mutating func submit(_ t: Admission.Ticket, authority: SessionControl) -> Bool {
        if let intent = t.intent, intent != authority.currentIntent {
            superseded += 1
            return false
        }
        issued.append(t.id)
        return true
    }
    mutating func verify(_ t: Admission.Ticket, authority: SessionControl) {
        if t.intent != authority.currentIntent { unknown += 1 }
    }
}

func schedulerCases() throws {
    var q = Admission()
    let authority = try SessionControl()
    let cheap = PrincipalID("a")
    let costly = PrincipalID("b")
    for _ in 0..<8 {
        _ = q.offer(cheap, cost: 1, at: 10)
        _ = q.offer(costly, cost: 4, at: 10)
    }
    try check(q.offer(cheap, at: 11) == nil, "principal cap")
    var seen: [PrincipalID] = []
    while let ticket = q.take() {
        seen.append(ticket.principal)
        try check(q.finish(ticket), "first completion")
        try check(!q.finish(ticket, cancelled: true), "duplicate completion")
        try check(q.release(ticket, delivered: true), "first release")
        try check(!q.release(ticket, delivered: false), "duplicate release")
    }
    try check(seen.count == 16 && seen[4] == costly && seen[9] == costly, "unequal costs and FIFO")
    try balanced(q.totals)

    var tickets: [Admission.Ticket] = []
    for i in 0..<32 {
        let principal = PrincipalID("burst.\(i%4)")
        let t = q.offer(
            principal, cost: i % 4 + 1, intent: i % 2 == 0 ? authority.currentIntent : nil, at: 12)
        guard let t else { throw Failure.mismatch("early rejection") }
        tickets.append(t)
    }
    for _ in 0..<200 {
        try check(q.offer(PrincipalID("late"), at: 13) == nil, "unreserved saturation")
    }
    try check(q.oldest(at: 15) == 3 && q.totals.peakQueued == 32, "ingress age")
    try check(!q.release(tickets[1], delivered: true), "premature release")
    try check(!q.finish(tickets[1]) && q.finish(tickets[1], cancelled: true), "queued cancellation")
    guard let started = q.take() else { throw Failure.mismatch("empty admission") }
    var effects = Recorder()
    try check(effects.submit(started, authority: authority), "initial dispatch")
    let done = DispatchSemaphore(value: 0)
    DispatchQueue.global().async {
        authority.supersede()
        done.signal()
    }
    try check(done.wait(timeout: .now() + 1) == .success, "preemption deadlock")
    effects.verify(started, authority: authority)
    q.finish(started)
    while let t = q.take() {
        let sent = effects.submit(t, authority: authority)
        q.finish(t, cancelled: !sent)
    }
    try check(
        effects.issued.count == 16 && effects.superseded == 15 && effects.unknown == 1,
        "stale submission or interference with independent reads")
    try check(
        q.held == 32 && q.totals.terminal == 32 && q.totals.unresolved == 0,
        "reserved outcomes survive backlog")
    try check(q.offer(PrincipalID("other"), at: 50) == nil, "terminal storage overcommit")
    for (i, t) in tickets.enumerated() { q.release(t, delivered: i % 3 != 0) }
    try balanced(q.totals)
    try check(q.held == 0 && q.totals.undelivered == 11, "terminal cleanup")

    // Long-lived streams reserve their own terminal space without blocking all reads.
    var open: [Admission.Ticket] = []
    for i in 0..<Admission.streams {
        guard let t = q.offer(PrincipalID("s\(i)"), stream: true, at: 100), q.take() == t else {
            throw Failure.mismatch("stream starvation")
        }
        open.append(t)
    }
    try check(q.offer(cheap, stream: true, at: 100) == nil, "stream cap")
    try check(q.offer(cheap, at: 100) != nil, "reader capacity")
    if let t = q.take() { open.append(t) }
    for t in open {
        q.finish(t, cancelled: true)
        q.release(t, delivered: false)
    }
    try balanced(q.totals)
    print("PASS · unequal costs, reservations, rejection, supersession, uncertain prior issue and cleanup")
}

func cursorCases() throws {
    let sid = SessionID(UUID().uuidString.lowercased())
    var r = Request(.watch)
    r.limit = 3
    var s = Stream(r, session: sid, at: 1)
    try check(s.next(3, at: 2) == .seed && !s.due(3, at: 4), "initial snapshot")
    try check(s.next(4, at: 3) == .change, "step")
    try check(s.next(9, at: 4) == .gap && s.cursor == nil, "hidden gap")
    try check(s.next(12, at: 5) == .seed && s.next(13, at: 6) == .end, "bounded resync")
    r.after = "\(sid.rawValue)/9"
    s = Stream(r, session: sid, at: 1)
    try check(s.next(9, at: 1) == nil && s.next(10, at: 2) == .change, "resume from cursor")
    try check(s.next(14, at: 3) == .change && s.cursor == 11, "short gap catch-up")
    try check(s.next(14, at: 1 + 31 * sec) == .end, "time cap")
    for old in ["\(UUID().uuidString)/1", "\(sid.rawValue)/\(UInt64.max)", "\(sid.rawValue)/1"] {
        r.after = old
        s = Stream(r, session: sid, at: 1)
        try check(s.next(7, at: 2) == .gap && s.next(8, at: 3) == .seed, "foreign or lost cursor")
    }
    print("PASS · single-slot gap, resume, future cursor, session rollover, reseed and terminal bounds")
}
