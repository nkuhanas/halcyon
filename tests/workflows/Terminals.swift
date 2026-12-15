import AppWorkflows
import DesktopCore

private let login = SessionID("launch-test")
private func window(_ n: UInt64) -> WindowID { WindowID(session: login, epoch: 3, generation: n) }
private let home = SpaceID("owner.9")
private let request = TerminalRequest(ticket: 16, navigation: 12, session: login, source: Stamp(epoch: 3, sequence: 4),
                                      destination: home, anchor: window(3), deadline: 20)
private let born = LaunchWitness(ticket: 16, instance: .init(pid: 5012, birth: 42))
private let candidate = TerminalWindow(witness: born, id: window(6), home: nil)

private struct Peer: TerminalTransport {
    var now: Tick = 1
    var witness = born
    var launches = 0
    var data: [UInt8] = []
    mutating func launchNewInstance(_ command: TerminalRequest) throws(WorkflowIssue) -> [UInt8] {
        guard command.ticket == request.ticket else { throw .uncorrelated }
        launches += 1
        return try Readback(Stamp(epoch: 3, sequence: 5), witness).encoded()
    }
    var readDelay: Tick = 0
    mutating func windows(for witness: LaunchWitness) -> [UInt8] {
        now += readDelay
        return data
    }
    mutating func supply(_ rows: [TerminalWindow], _ seq: UInt64, epoch: UInt64 = 3) throws {
        data = try Readback(Stamp(epoch: epoch, sequence: seq), rows).encoded()
    }
}

private func issue(_ body: () throws -> Void) -> WorkflowIssue? {
    do { try body(); return nil }
    catch { return error as? WorkflowIssue ?? .malformed }
}

func terminals() throws {
    let decoy = TerminalWindow(witness: LaunchWitness(ticket: 1, instance: .init(pid: 24, birth: 7)),
                                id: window(4), home: home)
    let stale = TerminalWindow(witness: LaunchWitness(ticket: 16, instance: .init(pid: 5012, birth: 99)),
                                id: window(7), home: nil)
    var peer = Peer()
    var pending = GhosttyLaunch(request, lastGeneration: 5)
    try pending.begin(using: &peer, prior: [decoy.witness.instance])
    for (rows, reason) in [([decoy], WorkflowIssue.lostEvidence), ([stale], .uncorrelated),
                           ([TerminalWindow(witness: born, id: window(1), home: nil)], .reused),
                           ([candidate, TerminalWindow(witness: born, id: window(7), home: nil)], .ambiguous)] {
        var ticket = pending
        try peer.supply(rows, 6)
        try expect(issue { _ = try ticket.locate(using: &peer, navigation: 12, tiled: []) } == reason,
                   "accepted \(reason) launch")
    }
    var ambiguous = pending
    try peer.supply([candidate, TerminalWindow(witness: born, id: window(7), home: nil)], 6)
    try expect(issue { _ = try ambiguous.locate(using: &peer, navigation: 12, tiled: [window(3)]) } == .ambiguous,
               "two ticket matches")
    try peer.supply([candidate], 7)
    try expect(issue { _ = try ambiguous.locate(using: &peer, navigation: 12, tiled: [window(3)]) } == .ambiguous,
               "survivor turned ambiguity into authority")
    for (navigation, anchor, attention) in [(UInt64(12), true, true), (13, true, false), (12, false, false)] {
        var ticket = pending
        let tiled: Set<WindowID> = anchor ? [window(3)] : []
        try peer.supply([candidate, decoy], 6)
        let plan = try ticket.locate(using: &peer, navigation: navigation, tiled: tiled)
        try expect(plan.destination == home && plan.row.id == window(6) && plan.attentionEligible == attention
                   && plan.anchor == (anchor ? window(3) : nil), "destination and activation conflated")
        try expect(issue { _ = try ticket.locate(using: &peer, navigation: navigation, tiled: tiled) } == .stale,
                   "duplicate placement")
        try peer.supply([candidate], 7)
        try expect(issue { try ticket.verify(using: &peer, until: 20) } == .noEffect, "home guessed from witness")
        try peer.supply([TerminalWindow(witness: born, id: window(7), home: home)], 8)
        try expect(issue { try ticket.verify(using: &peer, until: 20) } == .reused, "substituted exact window")
        try peer.supply([TerminalWindow(witness: born, id: window(6), home: home)], 9)
        try ticket.verify(using: &peer, until: 20)
        var delayed = peer
        delayed.readDelay = 19
        let placed = TerminalWindow(witness: born, id: window(6), home: home)
        try delayed.supply([placed], 11)
        try expect(issue { try ticket.verify(using: &delayed, until: 20) } == .expired, "late read accepted")
        delayed.readDelay = 0
        try delayed.supply([placed], 10)
        try expect(issue { try ticket.verify(using: &delayed, until: 30) } == .stale, "older read revived evidence")
        try expect(peer.launches == 1, "recovery relaunched")
    }
    var reused = GhosttyLaunch(request, lastGeneration: 5)
    try expect(issue { try reused.begin(using: &peer, prior: [born.instance]) } == .reused, "existing process")
    try expect(issue { try reused.begin(using: &peer, prior: []) } == .uncorrelated, "duplicate process launch")
    try peer.supply([candidate], 5)
    try expect(issue { _ = try pending.locate(using: &peer, navigation: 12, tiled: []) } == .stale, "old observation")
    try peer.supply([candidate], 6, epoch: 4)
    try expect(issue { _ = try pending.locate(using: &peer, navigation: 12, tiled: []) } == .stale, "source restart")
    peer.data = [0]
    try expect(issue { _ = try pending.locate(using: &peer, navigation: 12, tiled: []) } == .malformed, "torn read")
    peer.now = 20
    try peer.supply([candidate], 6)
    try expect(issue { _ = try pending.locate(using: &peer, navigation: 12, tiled: []) } == .expired, "deadline equality")
    print("PASS · Ghostty synthetic launch witness, window lifetime, attention and independent placement")
}
