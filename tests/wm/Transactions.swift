import DesktopCore
import Foundation
import OwnerDesktop
import WindowPlanner
import WindowSession

final class Simulation: FramePort {
    enum Fault: CaseIterable { case drop, drift, partial, lost, late, timeout, reused }
    var sequence: UInt64 = 1
    var frames: [ManagedWindow: Rect] = [:]
    var submitted = 0
    var onRead: ((Bool) throws -> Void)?
    var beforeSend: (() -> Void)?
    var afterSend: ((PlacementRequest, () throws -> Void, inout FrameSettlement.Progress?) throws -> Void)?
    var onSubmit: ((PlacementRequest) -> Void)?
    var fault: Fault?
    var trip = 0
    var blocked = false
    var clamp = 0

    func authorized() throws {
        if blocked { throw TrialError.lost }
    }

    func read(_ expected: Set<ManagedWindow>, confirming: [ManagedWindow: PlacementRequest],
              checking: () throws -> Void) throws -> FrameSample {
        try authorized()
        try checking()
        try onRead?(!confirming.isEmpty)
        try checking()
        if submitted < trip || fault != .late { sequence += 1 }
        if submitted >= trip && fault == .timeout { throw TrialError.timeout }
        return FrameSample(sequence: sequence, tick: sequence, frames: frames.filter { expected.contains($0.key) })
    }

    func submit(_ request: PlacementRequest, checking: () throws -> Void, progress: inout FrameSettlement.Progress?,
                beforeFirstWrite: () throws -> Void) throws {
        try authorized()
        beforeSend?()
        try beforeFirstWrite()
        submitted += 1
        onSubmit?(request)
        if submitted == trip {
            switch fault {
            case .lost: blocked = true
            case .drop: return
            case .partial:
                frames[request.window] = request.desired.offset(x: request.expected.x, y: request.expected.y + 7)
                return
            case .drift:
                frames[request.window] = request.desired.offset(x: request.desired.x - 3, y: request.desired.y)
                return
            case .reused: frames[request.window] = nil; return
            case .late, .timeout, nil: break
            }
        }
        let r = request.desired
        frames[request.window] = request.visible ? r : r.offset(x: r.x, y: r.y - clamp)
        try afterSend?(request, checking, &progress)
    }
}

func exercise() throws -> (Transactions, Simulation, ManagedWindow, ManagedWindow) {
    let fixture = try Rig()
    let frames = Simulation()
    frames.frames[fixture.a] = Rect(200, 200, 352, 330)
    frames.frames[fixture.b] = Rect(620, 200, 352, 330)
    let state = try OwnerDesk(session: fixture.session, screens: fixture.screens, visible: [1, 11], selected: 1,
                              adopting: [Resident(fixture.a, slot: 1, frame: frames.frames[fixture.a]!)], focused: nil)
    return (Transactions(state, frames), frames, fixture.a, fixture.b)
}

func checkTransactions() throws {
    do {
        let state = try Rig()
        let cold = try OwnerDesk(session: state.session, screens: state.screens, visible: [1, 11],
                                 selected: 1, adopting: [], focused: nil)
        let sink = Simulation()
        let tx = Transactions(cold, sink)
        try tx.apply(.acquire)
        sink.frames[state.a] = Rect(100, 130, 600, 280)
        refuses { try tx.apply(.arrived(state.a, 1, Placement(), floating: false), observeOnly: true) }
        check(sink.submitted == 0 && !tx.uncertain && tx.desk.members.isEmpty)
        try tx.apply(.arrived(state.a, 1, Placement(), floating: true), observeOnly: true)
        check(sink.submitted == 0 && tx.desk.exposed(state.a))
        try tx.apply(.owner(OwnerIntent(.workspace(3))))
        check(Screen.parked(sink.frames[state.a]!, on: state.screens))
        try tx.apply(.owner(OwnerIntent(.workspace(1))))
        check(sink.frames[state.a] == Rect(100, 130, 600, 280))
        print("PASS · observe-only stream adoption on empty slot, no resize, deliberate navigation only")
    }
    try checkTimings()
    for clamp in [0, 27, 31, 47, 63, 64, 65, 71] {
        let (tx, port, first, second) = try exercise()
        port.clamp = clamp
        for step in ProofStep.allCases {
            let receipt = try tx.apply(step.edit(first, second))
            check(receipt.changed > 0 && receipt.firstSubmission != nil)
        }
        check(tx.commits == ProofStep.allCases.count && tx.writes == port.submitted && tx.visibleSplits == 1)
        check(tx.desk.members == [first, second] && !tx.uncertain && tx.desk.selected == 1)
        check(tx.desk.exposed(first) && tx.desk.exposed(second))
    }
    let (pending, sink, x, y) = try exercise()
    try pending.apply(ProofStep.tile.edit(x, y))
    try pending.apply(ProofStep.split.edit(x, y))
    let layout = pending.desk.layout
    let written = sink.submitted, sequence = sink.sequence
    let move = ProofStep.swap.edit(x, y)
    var checked = false
    refuses {
        try pending.apply(move) {
            checked = true
            check(sink.sequence > sequence && sink.submitted == written)
            throw WMFailure.focusChanged
        }
    }
    check(checked && !pending.uncertain && pending.desk.layout == layout && sink.submitted == written)
    try pending.apply(move)
    check(sink.submitted == written + 2)
    let (fail, bad, a, b) = try exercise()
    bad.clamp = 72
    try fail.apply(ProofStep.tile.edit(a, b))
    try fail.apply(ProofStep.split.edit(a, b))
    refuses { try fail.apply(ProofStep.solo.edit(a, b)) }
    check(fail.uncertain)
    for fault in Simulation.Fault.allCases {
        for affected in 1...2 {
            let (tx, port, first, second) = try exercise()
            try tx.apply(ProofStep.tile.edit(first, second))
            let before = tx.desk.layout
            port.trip = port.submitted + affected
            port.fault = fault
            let change = ProofStep.split.edit(first, second)
            refuses { try tx.apply(change) }
            check(tx.uncertain && tx.desk.layout == before && tx.commits == 1 && tx.visibleSplits == 0)
            let written = port.submitted
            refuses { try tx.apply(change) }
            check(written == port.submitted)
        }
    }
    print("PASS · 13 native operations at 8 edge offsets, 14 fault cases, no replay after uncertain effects")
}

private func checkTimings() throws {
    var record = OwnerTimings()
    check(record.report == nil)
    record.record(received: 5, started: 7, firstSubmission: nil, committed: 20)
    check(record.report?.submittedNS == nil)
    for i in 1...2_090 {
        record.record(received: 10, started: 12, firstSubmission: UInt64(i + 12), committed: UInt64(i + 42))
    }
    let data = record.report
    check(data?.count == 2_048 && data?.omitted == 43 && data?.withWrites == 2_047)
    check(data?.queueNS.max == 2 && data?.submittedNS?.median == 1_026 && data?.verifiedNS.max == 2_079)
    var launches = LaunchCounts()
    launches.requested = 3
    launches.started = 2
    launches.placed = 1
    let final = Progress.finished(WriterReceipt(writes: 67, frames: 2_048, visibleSplits: 1, input: data,
                                                stream: true, launches: launches, endedBy: .button))
    let wire = try Wire.encode(final)
    let decoded = try JSONDecoder().decode(Progress.self, from: wire)
    check(wire.count <= 1_024 && decoded == final)
}

// The scripted sequence from the retired timed proof. Each step is one edit.
private enum ProofStep: CaseIterable {
    case tile, split, swap, solo, restore, send, reveal, back, reunite, full, unmask, float, retile

    func edit(_ first: ManagedWindow, _ second: ManagedWindow) -> DesktopEdit {
        func key(_ command: Command, _ target: ManagedWindow? = nil) -> DesktopEdit {
            .owner(OwnerIntent(command, target: target))
        }
        switch self {
        case .tile: return .acquire
        case .split:
            return .arrived(second, 1, Placement(direction: .right, anchor: first.id, required: true), floating: false)
        case .swap: return key(.move(.right), first)
        case .solo, .restore: return key(.solo, first)
        case .send: return key(.send(2), second)
        case .reveal: return key(.workspace(2))
        case .back: return key(.send(1), second)
        case .reunite: return key(.workspace(1))
        case .full, .unmask: return key(.fullscreen, first)
        case .float, .retile: return key(.float, second)
        }
    }
}
