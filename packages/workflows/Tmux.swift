import DesktopCore

package struct TaskAttempt: Equatable, Sendable {
    package let project, task, host: String
    package let principal: PrincipalID
    package let attempt: UInt64

    package init(project: String, task: String, host: String, principal: PrincipalID, attempt: UInt64) {
        self.project = project
        self.task = task
        self.host = host
        self.principal = principal
        self.attempt = attempt
    }

    var valid: Bool {
        attempt > 0 && [project, task, host, principal.rawValue].allSatisfy { (1...96).contains($0.utf8.count) }
    }
}

package struct PaneAddress: Equatable, Sendable {
    package let server, process: ProcessBirth
    package let session, pane: UInt64

    package init(server: ProcessBirth, session: UInt64, pane: UInt64, process: ProcessBirth) {
        self.server = server
        self.session = session
        self.pane = pane
        self.process = process
    }
}

package struct PaneRequest: Equatable, Sendable {
    package let task: TaskAttempt
    package let endpoint: PaneAddress
    package let transport: SessionID

    package init(task: TaskAttempt, endpoint: PaneAddress, transport: SessionID) {
        self.task = task
        self.endpoint = endpoint
        self.transport = transport
    }

    // Only the addressed metadata query is expressible. No guessed pane
    // titles, terminal transcripts or arbitrary format from an application.
    package var arguments: [String] {
        ["display-message", "-p", "-t", "%\(endpoint.pane)",
         "#{pid}\t#{session_id}\t#{pane_id}\t#{pane_pid}\t#{pane_dead}"]
    }
}

package struct TaskUpdate: Sendable {
    package let attempt: TaskAttempt
    package let progress: UInt64

    package init(attempt: TaskAttempt, progress: UInt64) {
        self.attempt = attempt
        self.progress = progress
    }
}

// A real integration would have to establish both process births and
// authenticate the task update independently of the tmux metadata row.
package struct PaneObservation: Sendable {
    package let transport: SessionID
    package let stamp: Stamp
    package let row: [UInt8]
    package let serverBirth, processBirth: UInt64
    package let update: TaskUpdate?
    package let presentation: WindowID?

    package init(transport: SessionID, stamp: Stamp, row: [UInt8], serverBirth: UInt64, processBirth: UInt64,
                 update: TaskUpdate?, presentation: WindowID?) {
        self.transport = transport
        self.stamp = stamp
        self.row = row
        self.serverBirth = serverBirth
        self.processBirth = processBirth
        self.update = update
        self.presentation = presentation
    }

    func parse() throws(WorkflowIssue) -> (address: PaneAddress, exited: Bool) {
        guard !row.isEmpty else { throw .lostEvidence }
        guard row.count <= 192 else { throw .overflow }
        let fields = row.dropLast(row.last == 10 ? 1 : 0).split(separator: 9, omittingEmptySubsequences: false)
        guard fields.count == 5, fields[1].first == 36, fields[2].first == 37 else { throw .malformed }
        func number(_ digits: ArraySlice<UInt8>) throws(WorkflowIssue) -> UInt64 {
            guard !digits.isEmpty, digits.count == 1 || digits.first != 48 else { throw .malformed }
            var value: UInt64 = 0
            for byte in digits {
                guard (48...57).contains(byte) else { throw .malformed }
                let digit = UInt64(byte - 48)
                guard value <= (UInt64.max - digit) / 10 else { throw .overflow }
                value = 10 * value + digit
            }
            return value
        }
        let server = try ProcessBirth(pid: number(fields[0]), birth: serverBirth)
        let process = try ProcessBirth(pid: number(fields[3]), birth: processBirth)
        let dead = try number(fields[4])
        guard dead <= 1 else { throw .malformed }
        guard server.valid, process.valid else { throw .lostEvidence }
        let address = try PaneAddress(server: server, session: number(fields[1].dropFirst()),
                                      pane: number(fields[2].dropFirst()), process: process)
        return (address, dead == 1)
    }
}

package protocol PaneTransport {
    mutating func observe(_ request: PaneRequest) throws(WorkflowIssue) -> PaneObservation
}

package struct TaskMonitor: Sendable {
    package let request: PaneRequest
    private var last: Stamp?
    private var watermark: UInt64 = 0
    private var retired: WorkflowIssue?
    package private(set) var progress: UInt64?
    package private(set) var presentation: WindowID?
    package private(set) var issue: WorkflowIssue? = .lostEvidence
    package private(set) var verifiedPane = false

    package init(_ request: PaneRequest) { self.request = request }

    // Reconnection after a gap needs a fresh sample. A restarted server or
    // reused pane permanently retires this monitor, even for the same label.
    @discardableResult
    package mutating func refresh<T: PaneTransport>(using peer: inout T) -> WorkflowIssue? {
        progress = nil
        presentation = nil
        verifiedPane = false
        if let retired { return retired }
        do throws(WorkflowIssue) {
            guard request.task.valid, request.endpoint.server.valid, request.endpoint.process.valid,
                  (1...96).contains(request.transport.rawValue.utf8.count) else { throw .malformed }
            let sample = try peer.observe(request)
            guard sample.transport == request.transport else { throw .uncorrelated }
            guard sample.stamp.epoch > 0, sample.stamp.sequence > 0 else { throw .stale }
            if let last {
                guard sample.stamp.epoch == last.epoch else { throw .uncorrelated }
                guard sample.stamp.sequence > last.sequence else { throw .stale }
            }
            last = sample.stamp
            let (row, exited) = try sample.parse()
            guard row.server == request.endpoint.server else { throw .wrongServer }
            guard row == request.endpoint else { throw .wrongPane }
            guard !exited else { throw .paneExited }
            verifiedPane = true
            presentation = sample.presentation
            guard let update = sample.update else { throw .lostEvidence }
            guard update.attempt == request.task else { throw .wrongTask }
            guard update.progress >= watermark else { throw .stale }
            watermark = update.progress
            progress = watermark
            issue = nil
        } catch {
            issue = error
            if [.wrongServer, .wrongPane, .uncorrelated, .paneExited].contains(error) { retired = error }
        }
        return issue
    }
}
