import DesktopCore

// One value owns one attempt. Recovery can only read. It cannot change the
// original receipt, issue a retry, change directory or select a different tab.
package struct YaziReveal: Sendable {
    private let request: RevealRequest
    private var prepared: Readback<YaziState>?
    private var issueTime: Tick?
    private var latest: Stamp?
    package private(set) var receipt: WorkflowResult?

    package init(_ request: RevealRequest) { self.request = request }

    @discardableResult
    package mutating func run<T: YaziTransport>(using peer: inout T) -> WorkflowResult {
        if let receipt { return receipt }
        let result: WorkflowResult
        do throws(WorkflowIssue) {
            let ready = try prepare(&peer)
            guard peer.now < request.deadline else { throw WorkflowIssue.expired }
            prepared = ready
            issueTime = peer.now
            guard try peer.submit(RevealCommand(request: request, barrier: ready.stamp)) else {
                issueTime = nil
                throw WorkflowIssue.notIssued
            }
            try verify(&peer, until: request.deadline)
            result = .verified
        } catch {
            result = issueTime == nil ? .refused(error) : .effectUnknown(error)
        }
        receipt = result
        return result
    }

    package mutating func recover<T: YaziTransport>(using peer: inout T, until: Tick) -> WorkflowIssue? {
        guard case .effectUnknown = receipt else { return .notIssued }
        do { try verify(&peer, until: until) }
        catch { return error }
        return nil
    }

    // Even a negative read advances the sequence fence. A delayed successful
    // sample cannot overwrite fresher evidence on a subsequent recovery.
    private mutating func survey<T: YaziTransport>(_ peer: inout T) throws(WorkflowIssue) -> Readback<YaziState> {
        let cut = try Readback<YaziState>.parse(peer.snapshot(), after: latest)
        latest = cut.stamp
        return cut
    }

    private mutating func prepare<T: YaziTransport>(_ peer: inout T) throws(WorkflowIssue) -> Readback<YaziState> {
        guard request.operation > 0, request.tab.valid, request.file.valid, request.validParent,
              request.validInventory
        else { throw .malformed }
        let start = peer.now
        guard start < request.deadline else { throw .expired }
        let baseline = try survey(&peer)
        let target = try baseline.value.target(request)
        if target.loaded { return baseline }

        // A load event only triggers an independent resurvey. It never
        // supplies the receiver birth, tab state or the file's identity.
        for _ in 0..<32 {
            guard start <= peer.now, peer.now < request.deadline else { throw .expired }
            guard let line = try peer.nextEvent(until: request.deadline) else { break }
            let event = try YaziEvent.parse(line)
            guard event.loaded, event.session == request.tab.session, event.tab == request.tab.tab,
                  event.path.utf8.elementsEqual(request.parent.utf8) else { continue }
            let ready = try survey(&peer)
            let current = try ready.value.target(request)
            try ready.value.preserve(baseline.value, for: request.tab)
            if current.loaded { return ready }
        }
        throw peer.now >= request.deadline ? .expired : .waitingForLoad
    }

    private mutating func verify<T: YaziTransport>(_ peer: inout T, until: Tick) throws(WorkflowIssue) {
        guard let prepared, let issueTime else { throw .notIssued }
        guard issueTime <= peer.now, peer.now < until else { throw .expired }
        let current = try survey(&peer)
        guard issueTime <= peer.now, peer.now < until else { throw .expired }
        let tab = try current.value.target(request)
        try current.value.preserve(prepared.value, for: request.tab)
        guard tab.loaded, tab.hover == request.file.identity else { throw .noEffect }
    }
}
