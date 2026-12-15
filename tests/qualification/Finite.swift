import AeroSpaceReader
import Darwin
import DesktopCore
import Foundation
import LocalSystem
import Observer

// One byte per receive turn. Even if the socket coalesces all wakeups, split
// transcripts must cross two calls to receive inside the real finite poll loop.
private final class FiniteInput: ObservationPort {
    enum Event { case hint, result, connected, lost }
    let input: Socket
    let wake: Socket
    var descriptor: Int32 { input.fd }
    let batches: [[Event]]
    var reads = 0, requests = 0, stops = 0
    init(_ batches: [[Event]]) throws {
        (input, wake) = try Socket.pair()
        self.batches = batches
    }
    func subscribe() throws { throw Failure.mismatch("standalone subscribe") }
    func request() throws {
        requests += 1
        try wake.sendAll(Data(repeating: 1, count: batches.count), until: monotonic() + 100 * ms)
    }
    func receive() throws -> [SourceEvent] {
        guard try input.read(upTo: 1) != nil, reads < batches.count else { throw Reason.malformed }
        defer { reads += 1 }
        return batches[reads].map { event in
            switch event {
            case .result: return .observation(example(monotonic()), ReadCost())
            case .hint: return .invalidated
            case .connected: return .connected
            case .lost: return .lost(.disconnected)
            }
        }
    }
    func stop() {
        stops += 1
        input.closeNow()
        wake.closeNow()
    }
}

func finiteCases() throws {
    let p = try Profile.load()
    func run(_ input: FiniteInput, _ action: Action, fresh: Bool = false) throws -> Reply {
        var r = Request(action)
        r.fresh = fresh
        let reply = try OneShot.run(r, policy: p, makePort: { input })
        try check(input.requests == 1 && input.stops == 1, "extra finite read or leaked port")
        return reply
    }
    let together = try FiniteInput([[.hint, .result]])
    let apart = try FiniteInput([[.hint], [.result]])
    let a = try run(together, .health)
    let b = try run(apart, .health, fresh: true)
    try check(
        together.reads == 1 && apart.reads == 2
            && [a, b].allSatisfy {
                $0.quality == .unavailable && $0.health?.lastFailure == .invalidated
                    && $0.health?.hints == 1 && $0.backendVersion == nil
            },
        "finite hint + result: \(a.health?.lastFailure?.rawValue ?? "-")/\(together.reads), split: \(b.health?.lastFailure?.rawValue ?? "-")/\(apart.reads)"
    )
    let torn = try run(FiniteInput([[.hint], [], [.result]]), .snapshot, fresh: true)
    try check(
        torn.windows == nil && torn.focus == nil && torn.displays == nil && torn.workspaces == nil
            && torn.coverage?.completeMembership == false && torn.text.contains("invalidated"),
        "torn snapshot published")
    let clean = try run(FiniteInput([[], [.result]]), .snapshot)
    try check(clean.quality == .verified && clean.windows?.count == 2, "normal finite reply")
    for batch: [FiniteInput.Event] in [
        [.connected], [.hint, .connected], [.result, .result], [.result, .hint],
    ] {
        let malformed = try run(FiniteInput([batch]), .health)
        try check(malformed.health?.lastFailure == .protocolError, "malformed batch accepted \(batch)")
    }
    let overflow = try run(FiniteInput([Array(repeating: .hint, count: 129)]), .health)
    try check(overflow.health?.lastFailure == .outputLimit, "oversized finite batch")
    let lost = try run(FiniteInput([[.hint], [.lost]]), .health)
    try check(lost.health?.lastFailure == .disconnected, "source loss masked")
    print("PASS · standalone hint + result together/split, --fresh, rejected torn and malformed batches")
}

// Separate from offline replay. The check executable supplies the only child.
func finiteWorkerCases() throws {
    let p = try Profile.load()
    let request = try Request.parse(["health", "--fresh", "--json"])
    let actual = try OneShot.run(request, policy: p) { try AeroSpacePort() }
    try check(
        actual.health?.hints == 1 && actual.health?.lastFailure == .invalidated
            && actual.quality == .unavailable, "framed worker hint was not consumed")

    // Spend part of the budget before the first hint. Its missing receipt must
    // exhaust the original 1.5 s budget, without starting a second interval.
    let input = try FiniteInput([[.hint]])
    let began = monotonic()
    let late = try OneShot.run(request, policy: p) {
        usleep(750_000)
        return input
    }
    let elapsed = monotonic() - began
    try check(
        late.health?.lastFailure == .timeout && late.health?.hints == 1
            && input.reads == 1 && input.requests == 1 && input.stops == 1
            && elapsed >= 1_500 * ms && elapsed < 2 * sec, "finite budget \(elapsed) ns")
    print("PASS · private worker frames and hint without receipt, original deadline \(elapsed) ns")
}
