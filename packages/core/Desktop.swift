package struct FieldState: Sendable, Equatable, Codable {
    package let field: Facet
    package let quality: Quality
    package let reason: Reason?
    package let ageNs: Tick?
    package let validForNs: Tick
    package let sampledAt: Tick?
    package let lastGoodRevision: UInt64?
    package let lastGoodSequence: UInt64?
    package let attemptedSequence: UInt64?
    package let reportRevision: UInt64?
    package let reportSource: Reason?
    package var hasEvidence: Bool { lastGoodRevision != nil || reportRevision != nil }
    // Only a supplied indirect sample explains its own partial quality.
    fileprivate var failure: Reason? { quality == .partial && reportRevision != nil ? nil : reason }
}

private struct Evidence: Sendable {
    var sampled: Tick?
    var good: UInt64?
    var sequence: UInt64?
    var attempted: UInt64?
    var problem: Reason?
    var quality: Quality = .unavailable
    var reportRevision: UInt64?
    var reportSource: Reason?
    var ageAtRead: Tick = 0

    var aging: Bool {
        quality == .verified || (quality == .partial && reportRevision != nil)
    }

    mutating func record<T>(_ result: Reading<T>, revision: UInt64, sequence: UInt64) {
        attempted = sequence
        switch result {
        case .value(_, let time):
            self.sequence = sequence
            good = revision
            sampled = time
            problem = nil
            quality = .verified
            reportRevision = nil
            reportSource = nil
            ageAtRead = 0
        case .reported(_, let time, let age, let reason):
            good = nil
            self.sequence = nil
            sampled = time
            ageAtRead = age
            reportRevision = revision
            reportSource = reason
            quality = .partial
            problem = reason
        case .failed(let reason):
            quality = sampled == nil ? .unavailable : .stale
            problem = reason
        case .incomplete(let reason):
            quality = reportRevision == nil ? .partial : .stale
            problem = reason
        case .conflict(let reason):
            quality = .conflicting
            problem = reason
        }
    }

    mutating func stale(_ reason: Reason) {
        if aging {
            quality = .stale
            problem = reason
        }
    }
    func state(_ facet: Facet, _ lifetime: Tick, at now: Tick) -> FieldState {
        let age = sampled.map { sampled in
            let delta = now >= sampled ? now - sampled : 0
            return min(ageAtRead, Tick.max - delta) + delta
        }
        let expired = aging && (age ?? lifetime) >= lifetime
        return FieldState(
            field: facet, quality: expired ? .stale : quality,
            reason: expired ? .expired : problem, ageNs: age, validForNs: lifetime, sampledAt: sampled,
            lastGoodRevision: good, lastGoodSequence: sequence, attemptedSequence: attempted,
            reportRevision: reportRevision, reportSource: reportSource)
    }
}

package enum Change: String, Sendable, Codable {
    case seed, refreshed, focusChanged, membershipChanged, reportsChanged, topologyChanged, degraded, hinted,
        expired,
        disconnected, reconnect
}
package struct Explanation: Equatable, Sendable, Codable {
    package let revision: UInt64
    package let source: Stamp
    package let observedAt: Tick
    package let change: Change
    package let reason: Reason?
    package let attribution: String
    package let qualityAtPublication: Quality
}

package struct WorkspaceView: Sendable, Equatable {
    package let space: Space
    package let display: DisplayID?
    package let visible: Bool?
    package let occupied: Int?
    package let reportedOccupied: Int?
}
package struct DisplayView: Sendable, Equatable {
    package let id: DisplayID
    package let builtIn: Bool
    package let main: Bool
    package let x, y, width, height: Int
}
package struct WindowView: Sendable, Equatable {
    package let id: WindowID
    package let workspace: SpaceID
}
package struct Projection: Sendable, Equatable {
    package let workspaces: [WorkspaceView]
    package let displays: [DisplayView]
    package let windows: [WindowView]
    package let focused: SpaceID?
}

private struct PanelEntry: Sendable {
    let sample: PanelSample
    let ref: DisplayID
}
private struct WindowEntry: Sendable {
    let sample: WindowSample
    let ref: WindowID
}

// The owner supplies the session, observation order and clock. There is no I/O in a transition.
package struct Desktop: Sendable {
    package let desired: DesktopPolicy
    package let session: SessionID
    package let provider: SourceID
    package private(set) var epoch: UInt64 = 1
    package private(set) var sequence: UInt64 = 0
    package private(set) var revision: UInt64 = 0
    package private(set) var pending: Pending?
    package private(set) var version: String?
    package private(set) var focused: SpaceID?
    package private(set) var journal: [Explanation] = []
    private var evidence: [Facet: Evidence] = [:]
    private var generation: UInt64 = 0
    private var invalidation: UInt64 = 0
    private var panels: [UInt32: PanelEntry] = [:]
    private var assignments: [SpaceID: PlacementSample] = [:]
    private var windows: [UInt64: WindowEntry] = [:]
    private var counts: [SpaceID: Int] = [:]
    private var reportedCounts: [SpaceID: Int] = [:]
    private var attached: [SpaceID: DisplayID] = [:]
    private var knownVisibility = Set<UInt32>()
    private var instanceBreak = false
    private var displayBreak = false
    private var membershipCoverage: Set<SpaceID> = []
    private let historyLimit: Int

    package init(policy: DesktopPolicy, session: SessionID, provider: SourceID, historyLimit: Int = 128) {
        desired = policy
        self.session = session
        self.provider = provider
        self.historyLimit = max(1, min(4096, historyLimit))
    }

    package func state(_ facet: Facet, at now: Tick) -> FieldState {
        (evidence[facet] ?? Evidence()).state(facet, desired.limits[facet]!, at: now)
    }
    package func states(at now: Tick) -> [FieldState] { Facet.allCases.map { state($0, at: now) } }
    package func quality(at now: Tick) -> Quality {
        let flags = states(at: now).map(\.quality)
        if flags.allSatisfy({ $0 == .unavailable }) { return .unavailable }
        if flags.contains(.conflicting) { return .conflicting }
        if flags.contains(.partial) || flags.contains(.unavailable) { return .partial }
        return flags.contains(.stale) ? .stale : .verified
    }

    package var latestFailure: Reason? {
        guard let last = journal.last else { return nil }
        return states(at: last.observedAt).lazy.compactMap(\.failure).first
    }

    package var nextExpiry: Tick? {
        evidence.compactMap { key, item in
            guard item.aging, let time = item.sampled else { return nil }
            let limit = desired.limits[key]!
            let (deadline, overflow) = time.addingReportingOverflow(limit - min(limit, item.ageAtRead))
            return overflow ? Tick.max : deadline
        }.min()
    }

    @discardableResult package mutating func begin(at now: Tick, sequence requested: UInt64? = nil) -> Stamp?
    {
        guard pending == nil else { return nil }
        let next = requested ?? (sequence + 1)
        guard next > sequence else { return nil }
        sequence = next
        let stamp = Stamp(epoch: epoch, sequence: next)
        pending = Pending(stamp: stamp, started: now, invalidation: invalidation)
        return stamp
    }

    private mutating func note(_ change: Change, at now: Tick, reason: Reason? = nil) {
        revision += 1
        let internalCause = change == .expired || change == .reconnect || reason == .providerSlow
        let e = Explanation(
            revision: revision, source: Stamp(epoch: epoch, sequence: sequence),
            observedAt: now, change: change, reason: reason,
            attribution: internalCause ? "runtime" : "externalOrUnknown",
            qualityAtPublication: quality(at: now))
        if journal.count == historyLimit { journal.removeFirst() }
        journal.append(e)
    }

    package mutating func reconnect(at now: Tick) {
        epoch += 1
        sequence = 0
        pending = nil
        invalidation = 0
        evidence.removeAll()
        panels.removeAll()
        assignments.removeAll()
        attached.removeAll()
        knownVisibility.removeAll()
        windows.removeAll()
        counts.removeAll()
        reportedCounts.removeAll()
        membershipCoverage.removeAll()
        version = nil
        focused = nil
        instanceBreak = true
        displayBreak = true
        note(.reconnect, at: now, reason: .reseedRequired)
    }

    package mutating func invalidate(at now: Tick, reason: Reason = .invalidated) {
        invalidation += 1
        let lost = reason != .invalidated
        if lost {
            instanceBreak = true
            displayBreak = true
        }
        for field in Facet.allCases where lost || field != .backend {
            evidence[field]?.stale(reason)
        }
        note(lost ? .disconnected : .hinted, at: now, reason: reason)
    }

    // Loss of confidence while waiting must not invalidate the matching late sample.
    package mutating func markSlow(at now: Tick) {
        guard pending != nil else { return }
        for field in Facet.allCases { evidence[field]?.stale(.providerSlow) }
        note(.degraded, at: now, reason: .providerSlow)
    }

    @discardableResult package mutating func expire(at now: Tick) -> Bool {
        guard let earliest = nextExpiry, now >= earliest else { return false }
        for field in Facet.allCases where state(field, at: now).reason == .expired {
            evidence[field]?.stale(.expired)
            if field == .membership { instanceBreak = true }
            if field == .topology { displayBreak = true }
        }
        note(.expired, at: now, reason: .expired)
        return true
    }

    // Every reply must match the exact ticket issued before leaving the reducer.
    @discardableResult package mutating func finish(_ stamp: Stamp, with raw: Observation, at now: Tick)
        -> Reason?
    {
        guard stamp.epoch == epoch else { return .wrongEpoch }
        guard let request = pending, request.stamp == stamp, now >= request.started else {
            return .outOfOrder
        }
        pending = nil
        var sample = raw.validated(for: desired, pending: request, now: now)
        // A hint received after issue makes this read unsuitable as a new baseline.
        if request.invalidation != invalidation {
            sample.displays = .failed(.invalidated)
            sample.placement = .failed(.invalidated)
            sample.focus = .failed(.invalidated)
            sample.windows = .failed(.invalidated)
        }
        // A hint or a long sleep may cover the expiry timer. A successful reply
        // cannot re-establish identity across an already expired observation.
        for field in [Facet.membership, .topology] {
            let previous = state(field, at: now)
            if let age = previous.ageNs, age >= previous.validForNs {
                if field == .membership { instanceBreak = true } else { displayBreak = true }
            }
        }
        let before = focused
        let newRevision = revision + 1
        var change: Change = version == nil ? .seed : .refreshed
        evidence[.backend, default: Evidence()].record(
            sample.version, revision: newRevision, sequence: sequence)
        evidence[.topology, default: Evidence()].record(
            sample.displays, revision: newRevision, sequence: sequence)
        evidence[.placement, default: Evidence()].record(
            sample.placement, revision: newRevision, sequence: sequence)
        evidence[.focus, default: Evidence()].record(sample.focus, revision: newRevision, sequence: sequence)
        // With no count or usable candidate, retire the entire indirect inventory.
        // Its reason can be identical to the next attempt's missing-evidence reason.
        if case .incomplete = sample.windows, evidence[.membership]?.reportRevision != nil {
            evidence[.membership] = nil
            reportedCounts.removeAll()
            windows.removeAll()
            counts.removeAll()
            membershipCoverage.removeAll()
        }
        evidence[.membership, default: Evidence()].record(
            sample.windows, revision: newRevision, sequence: sequence)

        if let v = sample.version.value { version = v }
        if let ds = sample.displays.value {
            var next: [UInt32: PanelEntry] = [:]
            for d in ds.sorted(by: { $0.token < $1.token }) {
                if let old = panels[d.token], !displayBreak, old.sample == d {
                    next[d.token] = old
                } else {
                    generation += 1
                    next[d.token] = PanelEntry(
                        sample: d, ref: DisplayID(session: session, epoch: epoch, generation: generation))
                    if change != .seed { change = .topologyChanged }
                }
            }
            if change != .seed && panels.count != next.count { change = .topologyChanged }
            panels = next
            displayBreak = false
        } else {
            displayBreak = true
        }
        if let rows = sample.placement.value {
            assignments = Dictionary(uniqueKeysWithValues: rows.map { ($0.space.id, $0) })
            attached = assignments.compactMapValues { panels[$0.display]?.ref }
            knownVisibility = Set(rows.lazy.filter(\.visible).map(\.display))
        }
        if let f = sample.focus.value {
            focused = f
            if let before, f != before { change = .focusChanged }
        }
        if let ws = sample.windows.value {
            var next: [UInt64: WindowEntry] = [:]
            next.reserveCapacity(ws.count)
            counts.removeAll(keepingCapacity: true)
            for w in ws.sorted(by: { $0.token < $1.token }) {
                let id: WindowID
                if let old = windows[w.token], !instanceBreak,
                    old.sample.process == w.process, old.sample.incarnation == w.incarnation
                {
                    id = old.ref
                    if old.sample.space != w.space && change == .refreshed { change = .membershipChanged }
                } else {
                    generation += 1
                    id = WindowID(session: session, epoch: epoch, generation: generation)
                    if change == .refreshed { change = .membershipChanged }
                }
                next[w.token] = WindowEntry(sample: w, ref: id)
                counts[w.space, default: 0] += 1
            }
            if windows.count != next.count && change == .refreshed { change = .membershipChanged }
            windows = next
            if sample.windows.indirect {
                let newCounts = sample.publishedCounts ?? [:]
                // An expired candidate or a changed count cannot prove a window moved.
                if change == .membershipChanged || (change == .refreshed && newCounts != reportedCounts) {
                    change = .reportsChanged
                }
                reportedCounts = newCounts
                membershipCoverage.removeAll()
            } else {
                reportedCounts.removeAll()
                membershipCoverage = Set(assignments.keys)
            }
            instanceBreak = false
        } else {
            instanceBreak = true
        }
        let fields = states(at: now)
        let issue = fields.lazy.compactMap(\.failure).first
        note(issue == nil ? change : .degraded, at: now, reason: issue ?? fields.compactMap(\.reason).first)
        return nil
    }

    package func workspace(_ id: SpaceID, scope: ViewScope) -> WorkspaceView? {
        guard scope.allows(id), let row = assignments[id] else { return nil }
        let assigned = attached[id]
        let matched = panels[row.display]?.ref == assigned
        return WorkspaceView(
            space: row.space, display: scope.topology && matched ? assigned : nil,
            visible: matched && knownVisibility.contains(row.display) ? row.visible : nil,
            occupied: membershipCoverage.contains(id) ? counts[id, default: 0] : nil,
            reportedOccupied: reportedCounts[id])
    }
    package func project(_ scope: ViewScope) -> Projection {
        let ids = desired.slots + assignments.keys.filter { !desired.owner.contains($0) }.sorted()
        let workspaces = ids.compactMap { workspace($0, scope: scope) }
        let screens: [DisplayView] =
            scope.topology
            ? panels.values.sorted { $0.ref.generation < $1.ref.generation }.map {
                let d = $0.sample
                return DisplayView(
                    id: $0.ref, builtIn: d.builtIn, main: d.main, x: d.x, y: d.y, width: d.width,
                    height: d.height)
            } : []
        let instances: [WindowView] =
            scope.instances
            ? windows.values.filter { scope.allows($0.sample.space) }
                .sorted { $0.ref.generation < $1.ref.generation }.map {
                    WindowView(id: $0.ref, workspace: $0.sample.space)
                } : []
        return Projection(
            workspaces: workspaces, displays: screens, windows: instances,
            focused: focused.flatMap { scope.allows($0) ? $0 : nil })
    }
}
