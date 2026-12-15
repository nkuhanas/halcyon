import AppWorkflows
import DesktopCore

private struct PanePeer: PaneTransport, Sendable {
    private static let raw = Array("71\t$1\t%3\t103\t0\n".utf8)
    var progress: UInt64 = 0
    var presentation: WindowID?
    var sequence: UInt64 = 0

    mutating func observe(_ request: PaneRequest) -> PaneObservation {
        sequence += 1
        return PaneObservation(
            transport: TaskContext.query.transport, stamp: Stamp(epoch: 1, sequence: sequence),
            row: Self.raw, serverBirth: 41, processBirth: 6,
            update: TaskUpdate(attempt: TaskContext.query.task, progress: progress), presentation: presentation)
    }
}

struct TaskContext: Sendable {
    static let query = PaneRequest(
        task: TaskAttempt(project: "J", task: "T", host: "fixture", principal: PrincipalID("worker"), attempt: 3),
        endpoint: PaneAddress(server: ProcessBirth(pid: 71, birth: 41), session: 1, pane: 3,
                              process: ProcessBirth(pid: 103, birth: 6)),
        transport: SessionID("synthetic.link.1"))
    private var monitor = TaskMonitor(query)
    private var peer: PanePeer

    init(presentation: WindowID) {
        peer = PanePeer(presentation: presentation)
        monitor.refresh(using: &peer)
    }

    var project: String { Self.query.task.project }
    var task: String { Self.query.task.task }
    var pane: UInt64 { Self.query.endpoint.pane }
    var progress: Int { monitor.progress.flatMap { Int(exactly: $0) } ?? -1 }
    var presentation: WindowID? {
        get { monitor.presentation }
        set {
            peer.presentation = newValue
            monitor.refresh(using: &peer)
        }
    }

    mutating func step() {
        peer.progress += 1
        monitor.refresh(using: &peer)
    }

    var summary: String {
        guard monitor.verifiedPane, monitor.progress != nil else { return "Build status unknown" }
        return presentation == nil ? "Build running · detached" : "Build running · pane \(pane)"
    }
}
