import DesktopCore

package struct ProcessBirth: Codable, Hashable, Sendable {
    package let pid, birth: UInt64

    package init(pid: UInt64, birth: UInt64) {
        self.pid = pid
        self.birth = birth
    }

    var valid: Bool { pid > 0 && birth > 0 }
}

package struct TerminalRequest: Sendable {
    package let ticket, navigation: UInt64
    package let session: SessionID
    package let source: Stamp
    package let destination: SpaceID
    package let anchor: WindowID?
    package let deadline: Tick

    package init(ticket: UInt64, navigation: UInt64, session: SessionID, source: Stamp,
                 destination: SpaceID, anchor: WindowID?, deadline: Tick) {
        self.ticket = ticket
        self.navigation = navigation
        self.session = session
        self.source = source
        self.destination = destination
        self.anchor = anchor
        self.deadline = deadline
    }
}

package struct LaunchWitness: Codable, Equatable, Sendable {
    package let ticket: UInt64
    package let instance: ProcessBirth

    package init(ticket: UInt64, instance: ProcessBirth) {
        self.ticket = ticket
        self.instance = instance
    }
}

package struct TerminalWindow: Codable, Equatable, Sendable {
    package let witness: LaunchWitness
    package let id: WindowID
    package let home: SpaceID?

    package init(witness: LaunchWitness, id: WindowID, home: SpaceID?) {
        self.witness = witness
        self.id = id
        self.home = home
    }
}

package struct TerminalPlacement: Sendable {
    package let row: TerminalWindow
    package let destination: SpaceID
    package let anchor: WindowID?
    // A necessary condition only. The owner still fences attention at issue.
    package let attentionEligible: Bool
}

package protocol TerminalTransport {
    var now: Tick { get }
    mutating func launchNewInstance(_ request: TerminalRequest) throws(WorkflowIssue) -> [UInt8]
    mutating func windows(for witness: LaunchWitness) throws(WorkflowIssue) -> [UInt8]
}

// The trusted launch receipt vouches for process creation. Observations must
// independently tie exactly one new window to that receipt. Titles and
// application activation do not participate in either match.
package struct GhosttyLaunch: Sendable {
    package let request: TerminalRequest
    private var submitted = false
    private var witness: LaunchWitness?
    private var matched: WindowID?
    private var retired: WorkflowIssue?
    private var cut: Stamp
    private let watermark: UInt64

    package init(_ request: TerminalRequest, lastGeneration: UInt64) {
        self.request = request
        cut = request.source
        watermark = lastGeneration
    }

    package mutating func begin<T: TerminalTransport>(using peer: inout T, prior: Set<ProcessBirth>)
        throws(WorkflowIssue)
    {
        guard !submitted, prior.count <= 16_384, request.ticket > 0, request.source.epoch > 0,
              !request.session.rawValue.isEmpty, !request.destination.rawValue.isEmpty else { throw .uncorrelated }
        if let anchor = request.anchor {
            guard anchor.session == request.session, anchor.epoch == cut.epoch,
                  anchor.generation > 0, anchor.generation <= watermark else { throw .stale }
        }
        guard peer.now < request.deadline else { throw .expired }
        submitted = true
        let started = try Readback<LaunchWitness>.parse(peer.launchNewInstance(request), after: cut)
        guard started.value.ticket == request.ticket, started.value.instance.valid else { throw .uncorrelated }
        guard !prior.contains(started.value.instance) else { throw .reused }
        witness = started.value
        cut = started.stamp
    }

    package mutating func locate<T: TerminalTransport>(
        using peer: inout T, navigation: UInt64, tiled: Set<WindowID>
    ) throws(WorkflowIssue) -> TerminalPlacement {
        guard matched == nil else { throw .stale }
        if let retired { throw retired }
        let row: TerminalWindow
        do { row = try read(using: &peer, deadline: request.deadline) }
        catch {
            // Losing one of two matches cannot tell us which window was
            // originally intended. Require an independent new ticket.
            if error == .ambiguous || error == .uncorrelated || error == .reused { retired = error }
            throw error
        }
        matched = row.id
        let anchor = request.anchor.flatMap { tiled.contains($0) ? $0 : nil }
        return TerminalPlacement(row: row, destination: request.destination, anchor: anchor,
                                 attentionEligible: navigation == request.navigation && anchor == request.anchor)
    }

    // Verification and read-only recovery can never launch or return a second
    // placement. A new read deadline can resolve evidence after an uncertain
    // effect without renewing the original dispatch authorization.
    package mutating func verify<T: TerminalTransport>(using peer: inout T, until: Tick)
        throws(WorkflowIssue)
    {
        guard let matched else { throw .uncorrelated }
        let row = try read(using: &peer, deadline: until)
        guard matched == row.id else { throw .reused }
        guard row.home == request.destination else { throw .noEffect }
    }

    private mutating func read<T: TerminalTransport>(using peer: inout T, deadline: Tick)
        throws(WorkflowIssue) -> TerminalWindow
    {
        guard let witness else { throw .uncorrelated }
        guard peer.now < deadline else { throw .expired }
        let report = try Readback<[TerminalWindow]>.parse(peer.windows(for: witness), after: cut)
        cut = report.stamp
        guard peer.now < deadline else { throw .expired }
        guard report.value.count <= 128 else { throw .overflow }
        guard Set(report.value.map(\.id)).count == report.value.count else { throw .ambiguous }
        let candidates = report.value.filter { $0.witness == witness }
        guard !report.value.contains(where: {
            ($0.witness.instance.pid == witness.instance.pid || $0.witness.ticket == witness.ticket)
                && $0.witness != witness
        }) else { throw .uncorrelated }
        guard let row = candidates.first else { throw .lostEvidence }
        guard candidates.count == 1 else { throw .ambiguous }
        guard row.id.session == request.session, row.id.epoch == request.source.epoch,
              row.id.generation > watermark else { throw .reused }
        return row
    }
}
