import AppWorkflows
import Delegation
import DesktopCore
import PlatformSimulator
import WindowPlanner

// Independent synthetic app instance. Its first report is a newly mapped
// window. Only the executor's device readback can establish the actual home.
private struct TerminalPeer: TerminalTransport, Sendable {
    var now: Tick
    var row: TerminalWindow?
    private(set) var witness: LaunchWitness?
    private var stamp = Stamp(epoch: 1, sequence: 0)

    init(now: Tick) { self.now = now }

    mutating func launchNewInstance(_ request: TerminalRequest) throws(WorkflowIssue) -> [UInt8] {
        guard witness == nil else { throw .reused }
        let created = LaunchWitness(ticket: request.ticket,
                                    instance: ProcessBirth(pid: 10_000 + request.ticket, birth: request.ticket))
        witness = created
        stamp = Stamp(epoch: request.source.epoch, sequence: request.source.sequence + 1)
        return try Readback(stamp, created).encoded()
    }

    mutating func windows(for witness: LaunchWitness) throws(WorkflowIssue) -> [UInt8] {
        guard let row, self.witness == witness else { throw .lostEvidence }
        stamp = Stamp(epoch: stamp.epoch, sequence: stamp.sequence + 1)
        return try Readback(stamp, [row]).encoded()
    }
}

struct LaunchTicket: Sendable {
    let attention: AttentionTicket
    let due: Int
    let destination: SpaceID
    private let platformEpoch: UInt64
    private var peer: TerminalPeer
    private var operation: GhosttyLaunch

    init(state: LayoutState, platformEpoch: UInt64, serial: UInt64, lastWindow: UInt64,
         attention: AttentionTicket, now: Int, due: Int) throws {
        self.platformEpoch = platformEpoch
        self.attention = attention
        self.due = due
        destination = state.selected
        let latest = state.version
        let request = TerminalRequest(
            ticket: serial, navigation: latest.navigation, session: latest.session, source: latest.source,
            destination: destination, anchor: state.trees[destination]?.selected, deadline: UInt64(now) + 25)
        let applications = Set(state.trees.values.flatMap { tree in
            tree.members.map { ProcessBirth(pid: $0.process, birth: $0.birth) }
        })
        var peer = TerminalPeer(now: UInt64(now))
        var operation = GhosttyLaunch(request, lastGeneration: lastWindow)
        try operation.begin(using: &peer, prior: applications)
        self.operation = operation
        self.peer = peer
    }

    mutating func locate(in state: LayoutState, platformEpoch: UInt64, next: UInt64, at now: Int) throws
        -> TerminalPlacement
    {
        guard self.platformEpoch == platformEpoch, let witness = peer.witness, let tree = state.trees[destination],
              state.version.source.epoch == operation.request.source.epoch else { throw WorkflowIssue.stale }
        peer.now = UInt64(now)
        peer.row = TerminalWindow(witness: witness, id: Fixture.window(next).id, home: nil)
        return try operation.locate(using: &peer, navigation: state.version.navigation, tiled: Set(tree.leaves.map(\.id)))
    }

    mutating func verify(_ device: SimScene) throws {
        guard let row = peer.row, let seen = device.windows.first(where: { $0.id.id == row.id }) else {
            throw WorkflowIssue.lostEvidence
        }
        let observed = ProcessBirth(pid: seen.id.pid, birth: seen.id.birth)
        let witness = LaunchWitness(ticket: row.witness.ticket, instance: observed)
        peer.row = TerminalWindow(witness: witness, id: seen.id.id, home: seen.space)
        try operation.verify(using: &peer, until: operation.request.deadline)
    }
}
