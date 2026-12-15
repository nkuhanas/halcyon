import DesktopCore

// One value owned by the desktop's sequential reducer. The only way to reach
// the in-memory sink is a nonescaping dispatch while the owner holds this value.
package struct DelegationBroker: Sendable {
    package static let channelLimit = 100
    package static let historyLimit = 256
    package static let retryLimit = 16
    // Reserve quarantine capacity while admitting work, even for effects whose
    // ordinary completion would need none. Refuse writes rather than evict doubt.
    private static let quarantineLimit = 4096

    // Retain private intents only for live dispatch, retry and unresolved
    // recovery. Audit and client receipts contain no model or layout payloads.
    struct Retry: Sendable {
        let record: LeaseReceipt
        let intent: LeaseIntent
    }

    struct Grant: Sendable {
        let channel: LeaseChannel
        let identity: FixtureIdentity
        let scope: LeaseScope
        let allowed: Set<LeaseAction>
        var highestKey: UInt64 = 0
        var pending: [UInt64] = []
        var feed = LeaseFeed()
        var widget: String?
        var lastUpdate: Tick?

        // Owner audit pressure must not be observable through a client's
        // receipt/retry window. Bound both records and referenced targets.
        var history: [Retry] = []
        private(set) var historyTargets = 0

        mutating func remember(_ record: LeaseReceipt, intent: LeaseIntent) {
            guard allowed.contains(.receipt) else { return }
            while history.count == DelegationBroker.retryLimit || historyTargets + record.targets.count > 1024 {
                historyTargets -= history.removeFirst().record.targets.count
            }
            historyTargets += record.targets.count
            history.append(Retry(record: record, intent: intent))
        }
    }

    private struct Hold: Sendable {
        let witness: Witness
        let id: UInt64
        let action: LeaseAction
        let target: LeaseWindow
        let revision: UInt64
        let source: Stamp
        let change: LeaseChange?
        let model: LeaseModelEdit?
    }

    private struct Admission: Sendable {
        let intent: LeaseIntent
        var source: Stamp?
    }

    private let login: SessionID
    private let issuer = Witness()
    private var serial: UInt64 = 0
    private var consumed: UInt64 = 0
    private var nextGeneration: UInt64
    private var attention: UInt64 = 0
    private var due = Tick.max

    var grants: [UInt64: Grant] = [:]
    private var admissions: [UInt64: Admission] = [:]
    private var records: [UInt64: LeaseReceipt] = [:]
    private var settled: [UInt64] = []
    private var oldest = 0
    private var reservedTargets = Set<WindowID>()
    private var quarantine: [WindowID: Hold] = [:]
    package private(set) var now: Tick = 0
    package private(set) var totals = LeaseTotals()

    package init(login: SessionID, startingGeneration: UInt64 = 1) {
        self.login = login
        nextGeneration = startingGeneration
    }

    // Only the trusted fixture owner calls this pair, in issuance order. A
    // channel is vended once. Text supplied by an agent never enrolls a caller.
    package mutating func issueIdentity(
        principal: PrincipalID, project: String, task: String, attempt: UInt64, session: SessionID
    ) -> FixtureIdentity {
        if serial < .max { serial += 1 }
        return FixtureIdentity(
            issuer: issuer, serial: serial, principal: principal, login: login,
            project: project, task: task, attempt: attempt, session: session)
    }

    package mutating func enroll(
        identity: FixtureIdentity, scope: LeaseScope, expires: Tick,
        allowed: Set<LeaseAction> = LeaseAction.background
    ) -> LeaseChannel? {
        guard identity.issuer === issuer, identity.serial > consumed,
            identity.attempt > 0, identity.login == login,
            [
                identity.project, identity.task, identity.principal.rawValue, identity.session.rawValue,
                login.rawValue,
            ]
            .allSatisfy({ (1...96).contains($0.utf8.count) }),
            (1...UInt64(UInt32.max)).contains(nextGeneration), expires > now,
            !allowed.isEmpty, allowed.isSubset(of: LeaseAction.background),
            grants.count < Self.channelLimit, scope.valid(in: login)
        else { return nil }
        let windowIDs = Set(scope.windows.map(\.id))
        var births: [UInt64: UInt64] = [:]
        for w in scope.windows { births[w.pid] = w.birth }
        for grant in grants.values {
            guard identity.principal != grant.identity.principal, identity.session != grant.identity.session,
                scope.allocation != grant.scope.allocation, scope.display != grant.scope.display,
                scope.workspace != grant.scope.workspace,
                scope.display.epoch == grant.scope.display.epoch,
                grant.scope.windows.allSatisfy({ !windowIDs.contains($0.id) && births[$0.pid, default: $0.birth] == $0.birth })
            else { return nil }
        }
        consumed = identity.serial
        let channel = LeaseChannel(witness: Witness(), generation: nextGeneration, expires: expires)
        grants[nextGeneration] = Grant(channel: channel, identity: identity, scope: scope, allowed: allowed)
        nextGeneration += 1
        due = min(due, expires)
        return channel
    }

    package func active(_ channel: LeaseChannel) -> Bool {
        now < channel.expires && grants[channel.generation]?.channel.witness === channel.witness
    }

    // The enrollment owner binds a separate authenticated transport to this
    // exact broker-issued identity. Never trust identity labels sent by a peer.
    package func subject(of channel: LeaseChannel) -> FixtureIdentity? {
        active(channel) ? grants[channel.generation]?.identity : nil
    }

    func allows(_ channel: LeaseChannel, _ action: LeaseAction) -> Bool {
        active(channel) && grants[channel.generation]?.allowed.contains(action) == true
    }

    // Resource turnover or lost host permission closes the entire generation.
    // Feed, retry, operation and widget authorization all use this same fence.
    @discardableResult
    package mutating func revalidate(
        _ channel: LeaseChannel, current: LeaseScope, permitted: Bool = true
    ) -> Bool {
        guard active(channel) else { return false }
        guard permitted, grants[channel.generation]?.scope == current else {
            revoke(channel, reason: permitted ? .identityChanged : .policyChanged)
            return false
        }
        return true
    }

    // The reducer supplies suspend-inclusive logical ticks before handling that
    // tick's work. Expiry has priority, including equality with the deadline.
    @discardableResult
    package mutating func advance(to tick: Tick) -> Bool {
        guard tick >= now else { return false }
        now = tick
        guard tick >= due else { return true }
        due = .max
        for generation in grants.keys.sorted() {
            guard let grant = grants[generation] else { continue }
            if now >= grant.channel.expires {
                revoke(grant.channel, reason: .expired)
                continue
            }
            due = min(due, grant.channel.expires)
            for id in grant.pending {
                guard let deadline = records[id]?.deadline else { continue }
                if deadline <= now { settle(id, reason: .timedOut) } else { due = min(due, deadline) }
            }
        }
        return true
    }

    // Revocation has no ingress or send-buffer dependency. Removing the grant
    // seals every path before even the first pending receipt is settled.
    @discardableResult
    package mutating func revoke(
        _ channel: LeaseChannel, reason: LeaseDenial = .revoked, didFence: () -> Void = {}
    ) -> Bool {
        guard grants[channel.generation]?.channel.witness === channel.witness,
            let retired = grants.removeValue(forKey: channel.generation)
        else { return false }
        nextGeneration += 1
        didFence()
        for id in retired.pending { settle(id, reason: reason) }
        return true
    }

    package mutating func suspend() {
        ownerIntent()
        for generation in grants.keys.sorted() {
            if let channel = grants[generation]?.channel { revoke(channel, reason: .suspended) }
        }
    }

    package func attentionTicket() -> AttentionTicket {
        AttentionTicket(issuer: issuer, generation: attention)
    }

    package mutating func ownerIntent() {
        if attention < .max { attention += 1 }
    }

    // Owner activity invalidates only foreground work, including a repeated
    // selection of the current slot. A display lease cannot mint this ticket.
    @discardableResult
    package mutating func issueAttention(_ ticket: AttentionTicket, _ issue: () -> Void) -> Bool {
        guard ticket.issuer === issuer, ticket.generation == attention, attention < .max else { return false }
        ownerIntent()
        issue()
        return true
    }

    package mutating func offer(
        _ channel: LeaseChannel, key: UInt64, intent: LeaseIntent, targets: Set<LeaseWindow>,
        revision: UInt64, deadline: Tick? = nil
    ) -> LeaseOffer {
        totals.offered += 1
        guard active(channel), let grant = grants[channel.generation] else { return deny(.denied) }
        let action = intent.action
        guard action == .layout || action == .editModel else {
            return deny(LeaseAction.background.contains(action) ? .denied : .attention)
        }
        guard grant.allowed.contains(action), !targets.isEmpty,
            targets.isSubset(of: grant.scope.windows),
            intent.valid(for: targets)
        else { return deny(.denied) }

        // Keep idempotency within a generation. Old keys stay unusable even
        // after their bounded receipt has been retired.
        guard (1...UInt64(UInt32.max)).contains(key) else { return deny(.staleKey) }
        let id = channel.generation << 32 | key
        let cutoff = min(deadline ?? channel.expires, channel.expires)
        if key <= grant.highestKey {
            guard grant.allowed.contains(.receipt), let prior = retry(id, for: grant)
            else { return deny(.staleKey) }
            guard prior.intent == intent, prior.record.targets == targets,
                prior.record.revision == revision, prior.record.deadline == cutoff
            else { return deny(.intentConflict) }
            totals.duplicate += 1
            return .duplicate(id)
        }
        guard cutoff > now else { return deny(.timedOut) }
        guard targets.allSatisfy({ quarantine[$0.id] == nil }) else { return deny(.quarantined) }
        guard grant.pending.count < 2, targets.allSatisfy({ !reservedTargets.contains($0.id) }),
            reservedTargets.count + quarantine.count + targets.count <= Self.quarantineLimit
        else { return deny(.busy) }

        totals.admitted += 1
        grants[channel.generation]?.highestKey = key
        grants[channel.generation]?.pending.append(id)
        reservedTargets.formUnion(targets.lazy.map(\.id))
        admissions[id] = Admission(intent: intent)
        records[id] = LeaseReceipt(
            id: id, key: key, generation: channel.generation, identity: grant.identity, scope: grant.scope,
            targets: targets, action: action, revision: revision, offeredAt: now, deadline: cutoff,
            order: totals.admitted, witness: channel.witness)
        due = min(due, cutoff)
        return .admitted(id)
    }

    private mutating func deny(_ reason: LeaseDenial) -> LeaseOffer {
        totals.denied += 1
        return .denied(reason)
    }

    // The trusted planner bridge computes the full affected set. A caller
    // declaring just one window of a two-leaf edit cannot narrow the check.
    @discardableResult
    package mutating func dispatch(
        _ channel: LeaseChannel, id: UInt64, current: LeaseScope, revision: UInt64,
        touching: Set<LeaseWindow>, performing intent: LeaseIntent, observedAt: Stamp, available: Bool = true,
        permitted: Bool = true,
        _ handoff: () -> Void
    ) -> Bool {
        guard active(channel), let record = records[id], record.generation == channel.generation,
            record.status == .queued, allows(channel, record.action),
            revalidate(channel, current: current, permitted: permitted)
        else { return false }
        let refusal: LeaseDenial?
        if record.action != intent.action {
            refusal = .denied
        } else if record.targets != touching {
            refusal = .wrongTarget
        } else if admissions[id]?.intent != intent {
            refusal = .intentConflict
        } else if record.revision != revision || observedAt.epoch == 0 || observedAt.sequence == .max {
            refusal = .staleRevision
        } else if !available {
            refusal = .unavailable
        } else {
            refusal = nil
        }
        if let refusal {
            settle(id, reason: refusal)
            return false
        }
        admissions[id]?.source = observedAt
        records[id]?.status = .issued
        records[id]?.issuedAt = now
        totals.issued += 1
        handoff()
        return true
    }

    @discardableResult
    package mutating func acknowledge(_ channel: LeaseChannel, id: UInt64) -> Bool {
        guard active(channel), let record = records[id], record.generation == channel.generation,
            record.status == .issued, record.acknowledgedAt == nil
        else { return false }
        records[id]?.acknowledgedAt = now
        return true
    }

    // Only the independent readback path can call verify. Acknowledgements
    // alone leave the original issue uncertain, including a late callback.
    @discardableResult
    package mutating func verify(
        _ channel: LeaseChannel, id: UInt64, current: LeaseScope, observedRevision: UInt64
    ) -> Bool {
        guard active(channel), let record = records[id], record.generation == channel.generation,
            record.status == .issued, revalidate(channel, current: current),
            observedRevision > record.revision
        else { return false }
        settle(id, observed: observedRevision)
        return true
    }

    @discardableResult
    package mutating func markUnknown(
        _ channel: LeaseChannel, id: UInt64, reason: LeaseDenial = .readbackMissing
    ) -> Bool {
        guard active(channel), let record = records[id], record.generation == channel.generation,
            record.status == .issued
        else { return false }
        settle(id, reason: reason)
        return true
    }

    @discardableResult
    package mutating func cancel(_ channel: LeaseChannel, id: UInt64) -> Bool {
        guard allows(channel, .cancel), let record = records[id],
            record.generation == channel.generation, record.finishedAt == nil
        else { return false }
        settle(id, reason: .cancelled)
        return true
    }

    private mutating func settle(_ id: UInt64, observed: UInt64? = nil, reason: LeaseDenial? = nil) {
        guard var record = records[id], record.finishedAt == nil,
            let admission = admissions.removeValue(forKey: id)
        else { return }
        grants[record.generation]?.pending.removeAll { $0 == id }
        reservedTargets.subtract(record.targets.lazy.map(\.id))
        record.finishedAt = now
        record.reason = reason
        if let observed {
            record.status = .verified
            record.observedRevision = observed
            totals.verified += 1
        } else if record.issuedAt != nil {
            record.status = .effectUnknown
            for target in record.targets {
                quarantine[target.id] = Hold(
                    witness: record.witness, id: record.id, action: record.action, target: target,
                    revision: record.revision, source: admission.source ?? Stamp(epoch: 0, sequence: .max),
                    change: admission.intent.changes[target], model: admission.intent.modelEdit)
            }
            totals.unknown += 1
        } else {
            record.status = .cancelled
            totals.cancelled += 1
        }
        records[id] = record
        grants[record.generation]?.remember(record, intent: admission.intent)
        // Pending outcomes are never evicted. Only terminals enter the ring.
        if settled.count == Self.historyLimit {
            records.removeValue(forKey: settled[oldest])
            settled[oldest] = id
            oldest = (oldest + 1) % Self.historyLimit
        } else {
            settled.append(id)
        }
    }

    // The recovery owner checks membership and the observation source. Each
    // hold survives grant retirement, audit eviction and unrelated readbacks.
    // Trust only a new image of the exact target from the original source.
    package func recoveryBlocker(
        _ channel: LeaseChannel, id: UInt64, action: LeaseAction, target: LeaseWindow, evidence: LeaseEvidence?
    ) -> LeaseDenial? {
        guard let held = quarantine[target.id], held.witness === channel.witness,
            held.id == id, held.action == action, held.target == target
        else { return .wrongTarget }
        guard let evidence else { return .readbackMissing }
        guard evidence.stamp.epoch == held.source.epoch, evidence.stamp.sequence > held.source.sequence
        else { return .staleRevision }
        switch evidence {
        case .layout(_, let observed):
            guard action == .layout, let change = held.change else { return .wrongTarget }
            guard observed == change.before || observed == change.after else { return .intentConflict }
        case .model(_, let revision, let payload):
            guard action == .editModel, let edit = held.model else { return .wrongTarget }
            guard revision > held.revision, revision - held.revision == 1 else { return .staleRevision }
            switch edit {
            case .increment: guard payload == nil else { return .intentConflict }
            case .replace(let expected): guard payload == expected else { return .intentConflict }
            }
        }
        return nil
    }

    @discardableResult
    package mutating func reconcile(
        _ channel: LeaseChannel, id: UInt64, action: LeaseAction, target: LeaseWindow, evidence: LeaseEvidence
    ) -> Bool {
        guard recoveryBlocker(channel, id: id, action: action, target: target, evidence: evidence) == nil
        else { return false }
        quarantine.removeValue(forKey: target.id)
        return true
    }

    private func retry(_ id: UInt64, for grant: Grant) -> Retry? {
        if grant.pending.contains(id), let record = records[id], let admission = admissions[id] {
            return Retry(record: record, intent: admission.intent)
        }
        return grant.history.first { $0.record.id == id }
    }

    // Transport handles must follow the same retention policy as receipts.
    // Asking what to retain never acknowledges a terminal outcome.
    package func retainsReceipt(_ channel: LeaseChannel, id: UInt64) -> Bool {
        guard allows(channel, .receipt), let grant = grants[channel.generation] else { return false }
        return retry(id, for: grant) != nil
    }

    // Client lookup reveals no global counters, internal revisions or hints
    // distinguishing an absent receipt from someone else's.
    package mutating func lookup(_ channel: LeaseChannel, id: UInt64) -> ClientReceipt? {
        guard allows(channel, .receipt), let grant = grants[channel.generation], let record = retry(id, for: grant)?.record
        else { return nil }
        if record.finishedAt != nil { records[id]?.delivered = true }
        return ClientReceipt(
            key: record.key, action: record.action, status: record.status, reason: record.reason)
    }

    // Link an admitted operation to an opaque transport handle in the same
    // sequential turn, without enumerating unrelated owner audit records.
    package func latestOperation(_ channel: LeaseChannel) -> UInt64? {
        guard active(channel), let grant = grants[channel.generation], grant.highestKey > 0 else { return nil }
        return channel.generation << 32 | grant.highestKey
    }

    // Owner inspection. Keep these aggregates outside every client projection.
    package var receipts: [LeaseReceipt] { records.values.sorted { $0.order < $1.order } }
    package var quarantined: Int { quarantine.count }
    package var reservations: Int { reservedTargets.count }
    package var activeCount: Int { grants.count }
}
