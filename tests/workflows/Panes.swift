import AppWorkflows
import DesktopCore

private let build = TaskAttempt(project: "P", task: "Build", host: "remote", principal: PrincipalID("A"), attempt: 6)
private let runner = PaneRequest(task: build,
    endpoint: PaneAddress(server: ProcessBirth(pid: 17, birth: 2), session: 0, pane: 5, process: .init(pid: 71, birth: 8)),
    transport: SessionID("registered.attempt.6"))
private func surface(_ generation: UInt64) -> WindowID {
    WindowID(session: SessionID("owner"), epoch: 3, generation: generation)
}

private struct PanePeer: PaneTransport {
    var raw: [UInt8] = Array("17\t$0\t%5\t71\t0\n".utf8)
    var sequence: UInt64 = 1
    var value: UInt64 = 1
    var server: UInt64 = 2
    var process: UInt64 = 8
    var epoch: UInt64 = 2
    var presentation: WindowID? = surface(1)
    var attempt: TaskAttempt? = build
    var transport = runner.transport

    mutating func observe(_ request: PaneRequest) throws(WorkflowIssue) -> PaneObservation {
        guard request == runner && request.arguments.prefix(4) == ["display-message", "-p", "-t", "%5"]
        else { throw .wrongPane }
        defer { sequence += 1 }
        return PaneObservation(transport: transport, stamp: Stamp(epoch: epoch, sequence: sequence), row: raw,
            serverBirth: server, processBirth: process,
            update: attempt.map { TaskUpdate(attempt: $0, progress: value) }, presentation: presentation)
    }
}

func panes() throws {
    var task = TaskMonitor(runner)
    var peer = PanePeer()
    try expect(task.refresh(using: &peer) == nil && task.progress == 1 && task.presentation == surface(1),
               "initial task")
    peer.value = 15
    peer.presentation = nil
    try expect(task.refresh(using: &peer) == nil && task.progress == 15 && task.presentation == nil,
               "detached progress")
    peer.presentation = surface(9)
    peer.value = 16
    try expect(task.refresh(using: &peer) == nil && task.progress == 16 && task.presentation == surface(9),
               "presentation reattached to same execution")
    peer.attempt = nil
    try expect(task.refresh(using: &peer) == .lostEvidence && task.verifiedPane && task.progress == nil,
               "visible terminal implied task state")
    peer.attempt = TaskAttempt(project: "P", task: "Build", host: "remote", principal: PrincipalID("A"), attempt: 5)
    try expect(task.refresh(using: &peer) == .wrongTask && task.progress == nil, "older task attempt")
    peer.attempt = build
    peer.value = 12
    try expect(task.refresh(using: &peer) == .stale && task.progress == nil, "progress regressed")
    peer.value = 17
    try expect(task.refresh(using: &peer) == nil && task.progress == 17, "fresh explicit progress")
    for (raw, why) in [
        ("", WorkflowIssue.lostEvidence), ("same-name-build-pane", .malformed),
        ("17\t$0\t%5\t71\t0\n17\t$0\t%2\t14\t0", .malformed),
        ("17\t0\t%5\t71\t0", .malformed), ("17\t$0\t%5\t18446744073709551616\t0", .overflow),
        (String(repeating: "x", count: 193), .overflow),
    ] {
        var interrupted = task, source = peer
        source.raw = Array(raw.utf8)
        try expect(interrupted.refresh(using: &source) == why && interrupted.presentation == nil
                   && interrupted.progress == nil && !interrupted.verifiedPane, "trusted missing pane · \(why)")
        source.raw = peer.raw
        try expect(interrupted.refresh(using: &source) == nil, "same-life recovery")
    }
    for i in 0...7 {
        var probe = task, test = peer
        let expected: WorkflowIssue
        switch i {
        case 0: test.server += 1; expected = .wrongServer
        case 1: test.process += 1; expected = .wrongPane
        case 2: test.raw = Array("17\t$0\t%6\t71\t0".utf8); expected = .wrongPane
        case 3: test.epoch += 1; expected = .uncorrelated
        case 4, 5, 6:
            test.raw = Array("17\t$0\t%5\t71\t1\n".utf8)
            if i == 4 { expected = .paneExited }
            else if i == 5 { test.process += 1; expected = .wrongPane }
            else { test.server += 1; expected = .wrongServer }
        default: test.transport = SessionID("other"); expected = .uncorrelated
        }
        try expect(probe.refresh(using: &test) == expected && !probe.verifiedPane && probe.progress == nil,
                   "failed to retire \(expected)")
        try expect(probe.refresh(using: &peer) == expected, "reused session accepted")
        try expect(task.progress == 17 && task.presentation == surface(9), "unrelated session corrupted")
    }
    print("PASS · tmux metadata parser, detached progress, reattachment, missing evidence and retired lifetimes")
}
