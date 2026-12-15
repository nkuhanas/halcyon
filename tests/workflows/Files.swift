import AppWorkflows
import DesktopCore
import Foundation

private let target = YaziTab(882, birth: 5, tab: 3)
private let directory = "/scratch/Δ Second, row"
private let file = YaziFile("Phase 2, résumé.md", identity: 99)
private let filesHere = [YaziFile("First", identity: 1), file]
private let inventory: Set<YaziTab> = [
    target, YaziTab(881, birth: 4, tab: 3), YaziTab(882, birth: 5, tab: 1), YaziTab(881, birth: 4, tab: 8),
]
private let request = RevealRequest(operation: 4, tab: target, inventory: inventory, parent: directory, file: file, deadline: 50)

private func survey(
    _ sequence: UInt64, address: YaziTab = target, active: Bool = true, loaded: Bool = true,
    hover: UInt64? = 1, changedDecoy: Int = 0, selection: [UInt64] = [1],
    entries: [YaziFile] = filesHere, epoch: UInt64 = 1,
    clipboard: UInt64 = 7, attention: UInt64 = 1, omitDecoy: Bool = false
) throws -> [UInt8] {
    let observed = YaziTabState(address, parent: directory, active: active, loaded: loaded, entries: entries,
                                hover: hover, selection: selection)
    let decoys = [YaziTab(881, birth: 4, tab: 3), YaziTab(882, birth: 5, tab: 1),
                  YaziTab(881, birth: 4, tab: 8)]
    let others = decoys.enumerated().map { index, tab in
        YaziTabState(tab, parent: "/scratch/Other", active: index == 0, loaded: true,
                     entries: [YaziFile(file.name, identity: 23)], hover: changedDecoy == index + 1 ? 23 : nil,
                     selection: [])
    }
    let state = YaziState(tabs: Array(others.dropLast(omitDecoy ? 1 : 0)) + [observed], clipboard: clipboard, attention: attention)
    return try Readback(Stamp(epoch: epoch, sequence: sequence), state).encoded()
}

private struct Recording: YaziTransport {
    var now: Tick = 1
    var cuts: [[UInt8]]
    var events: [[UInt8]] = []
    var submissions: [RevealCommand] = []
    var calls: [String] = []
    var rejects = false
    var losesAck = false

    mutating func snapshot() -> [UInt8] {
        calls.append("survey")
        return cuts.isEmpty ? [] : cuts.removeFirst()
    }
    mutating func nextEvent(until deadline: Tick) -> [UInt8]? {
        calls.append("event")
        now += 1
        return events.isEmpty ? nil : events.removeFirst()
    }
    mutating func submit(_ command: RevealCommand) throws(WorkflowIssue) -> Bool {
        calls.append("submit")
        if rejects { return false }
        submissions.append(command)
        if losesAck { throw .lostEvidence }
        return true
    }
}

func files() throws {
    let loaded = try YaziEvent.loadedLine(tab: target, parent: directory)
    let decoy = try YaziEvent.loadedLine(tab: .init(881, birth: 4, tab: 3), parent: directory)
    let wrongTab = try YaziEvent.loadedLine(tab: .init(882, birth: 5, tab: 1), parent: directory)
    let hover = Array("hover,0,882,{\"tab\":3,\"url\":\"\(directory)/\(file.name)\"}".utf8)
    let parsed = try YaziEvent.parse(hover)
    try expect(parsed.kind == "hover" && parsed.path == "\(directory)/\(file.name)" && parsed.tab == 3,
               "DDS line split through filename")
    for malformed in [[], [255], Array("load,0,882,{}".utf8), [UInt8](repeating: 65, count: 16_385)] {
        try expect((try? YaziEvent.parse(malformed)) == nil, "malformed DDS event")
    }
    let cold = try survey(1, loaded: false)
    let ready = try survey(2), complete = try survey(3, hover: file.identity)
    var peer = Recording(cuts: [cold, ready, complete], events: [decoy, hover, wrongTab, loaded])
    var operation = YaziReveal(request)
    try expect(operation.run(using: &peer) == .verified, "cold second row failed")
    try expect(peer.calls == ["survey", "event", "event", "event", "event", "survey", "submit", "survey"],
               "dispatch before load barrier")
    try expect(peer.submissions.first?.barrier == Stamp(epoch: 1, sequence: 2)
               && peer.submissions.first?.arguments == ["emit-to", "882", "reveal", "\(directory)/\(file.name)", "--no-dummy", "--tab=3"],
               "incorrect receiver or unsafe path encoding")
    try expect(operation.run(using: &peer) == .verified && peer.submissions.count == 1, "repeated delivery")
    let blockers: [([UInt8], WorkflowIssue)] = try [
        (survey(2, address: .init(882, birth: 4, tab: 3)), .wrongReceiver),
        (survey(2, active: false), .wrongTab), (survey(2, entries: [filesHere[0]]), .missingFile),
        (survey(2, entries: [filesHere[0], YaziFile(file.name, identity: 999)]), .missingFile),
        (survey(2, entries: [filesHere[0], YaziFile("Phase 2, re\u{301}sume\u{301}.md", identity: 99)]), .missingFile),
        (cold, .waitingForLoad), ([], .lostEvidence), ([0], .malformed), ([UInt8](repeating: 1, count: 65_537), .overflow),
    ]
    for (baseline, reason) in blockers {
        var peer = Recording(cuts: [baseline])
        var operation = YaziReveal(request)
        try expect(operation.run(using: &peer) == .refused(reason) && peer.submissions.isEmpty, "\(reason) preflight")
    }
    let postconditions: [([UInt8], WorkflowIssue)] = try [
        (survey(3, hover: 99, omitDecoy: true), .lostEvidence), (survey(3), .noEffect), (ready, .stale), (survey(3, hover: 99, selection: [99]), .selectionChanged),
        (survey(3, hover: 99, changedDecoy: 1), .decoyChanged), (survey(3, hover: 99, changedDecoy: 2), .decoyChanged),
        (survey(3, hover: 99, clipboard: 10), .clipboardChanged), (survey(3, hover: 99, attention: 2), .attentionChanged),
        (survey(3, hover: 99, epoch: 2), .stale), ([], .lostEvidence), ([255], .malformed),
    ]
    for (post, reason) in postconditions {
        var peer = Recording(cuts: [ready, post, try survey(8, hover: 99)])
        var operation = YaziReveal(request)
        let receipt = operation.run(using: &peer)
        try expect(receipt == .effectUnknown(reason), "unverified transport claimed success \(reason)")
        try expect(operation.recover(using: &peer, until: 52) == nil && operation.receipt == receipt
                   && peer.submissions.count == 1, "readback retried or rewrote original")
    }
    for parent in ["/scratch/Other", "/scratch/../scratch", "/scratch//Δ", "/scratch/\0", "relative"] {
        var peer = Recording(cuts: [ready, complete])
        var op = YaziReveal(RevealRequest(operation: 4, tab: target, inventory: inventory, parent: parent, file: file, deadline: 50))
        try expect(op.run(using: &peer) != .verified && peer.submissions.isEmpty, "parent mismatch")
    }
    var incomplete = Recording(cuts: [try survey(2, omitDecoy: true), try survey(3, hover: 99, omitDecoy: true)])
    var guarded = YaziReveal(request)
    try expect(guarded.run(using: &incomplete) == .refused(.lostEvidence) && incomplete.submissions.isEmpty,
               "decoy missing from every cut")
    for old in [UInt64(2), 9] {
        var loading = Recording(cuts: [cold, try survey(9, loaded: false), try survey(old), complete],
                                events: [loaded, loaded])
        var coldAttempt = YaziReveal(request)
        try expect(coldAttempt.run(using: &loading) == .refused(.stale) && loading.submissions.isEmpty,
                   "ready event replayed an older cut")
    }
    var reversed = Recording(cuts: [
        ready, try survey(9), complete, try survey(9, hover: 99), try survey(12),
        try survey(11, hover: 99), try survey(13, hover: 99),
    ])
    var observing = YaziReveal(request)
    try expect(observing.run(using: &reversed) == .effectUnknown(.noEffect), "failed reveal not recorded")
    for reason in [WorkflowIssue.stale, .stale, .noEffect, .stale] {
        try expect(observing.recover(using: &reversed, until: 50) == reason, "stale recovery accepted")
    }
    try expect(observing.recover(using: &reversed, until: 50) == nil && reversed.submissions.count == 1
               && observing.receipt == .effectUnknown(.noEffect), "late readback changed the original receipt")
    var stale = Recording(cuts: [cold, try survey(2, active: false)], events: [loaded])
    var retry = YaziReveal(request)
    try expect(retry.run(using: &stale) == .refused(.wrongTab) && stale.submissions.isEmpty, "tab switch")
    var lost = Recording(cuts: [ready, complete], losesAck: true)
    var pending = YaziReveal(request)
    try expect(pending.run(using: &lost) == .effectUnknown(.lostEvidence)
               && pending.recover(using: &lost, until: 50) == nil && lost.submissions.count == 1, "lost ack")
    var expiry = Recording(now: 49, cuts: [cold, ready], events: [loaded])
    var equal = YaziReveal(request)
    try expect(equal.run(using: &expiry) == .refused(.expired) && expiry.submissions.isEmpty, "deadline")
    print("PASS · Yazi private peer, two receivers, four tabs, exact cold second row and read-only recovery")
}
