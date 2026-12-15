import DesktopCore

package enum SimFault: Sendable {
    case normal, ignore, delay, partial(Int), resizeOnly, unobserved, lostAcknowledgement
}

package struct SimReceipt: Sendable, Equatable {
    package enum Outcome: String, Sendable {
        case verified, pending, effectUnknown, diverged, refused
    }
    package let operation: UInt64
    package let outcome: Outcome
    package let reason: SimReason
    package let acknowledged: Bool
    package let fence: SimFence
    package var issued: Bool { outcome != .refused }
}

package struct SimCommand: Sendable {
    package let operation: UInt64
    package let fence: SimFence
    package let edits: [SimEdit]
    package let affectedSpaces: Set<SpaceID>
    package let changesTopology: Bool
    let before: SimScene
    let desired: SimScene
}

// Keep the undo image and affected lifetime set, never a queued closure. The
// authority owner must abandon a held issue before processing revocation.
struct SimTransaction: Sendable {
    let fence: SimFence
    let edits: [SimEdit]
    let spaces: Set<SpaceID>
    let nextDisplays: [SimDisplay]
    let changesTopology: Bool
    var outcome: SimReceipt.Outcome = .pending
}

private struct Conflicts {
    private var aliases = Set<UInt64>()
    private var displays = Set<DisplayID>()
    private var births: [UInt64: UInt64] = [:]

    mutating func add(_ window: SimWindow?) {
        guard let window else { return }
        aliases.insert(window.id.window)
        births[window.id.pid] = window.id.birth
        if let display = window.display, window.visibility == .visible {
            displays.insert(display.id)
        }
    }

    func includes(_ window: SimWindow?) -> Bool {
        guard let window else { return false }
        if aliases.contains(window.id.window) || births[window.id.pid, default: window.id.birth] != window.id.birth
        {
            return true
        }
        if let display = window.display, window.visibility == .visible {
            return displays.contains(display.id)
        }
        return false
    }
}

// One value, owned by the offline desktop's sequential reducer. There is no
// timer or asynchronous sender. Issuing and resolving a transaction are
// separate from R2's subject, scope and final capability checks.
package struct SimExecutor: Sendable {
    private let origin = SimOrigin()
    let session: SessionID
    let epoch: UInt64
    var device: SimDevice
    var confirmed: SimScene
    var history: SimHistory
    var transactions: [UInt64: SimTransaction] = [:]
    var parking: [WindowID: SimWindow] = [:]
    var writer: SimWriter
    var writerGeneration: UInt64 = 1
    var ledgerEpoch: UInt64 = 1
    var ledgerSequence: UInt64 = 0
    var sourceEpoch: UInt64 = 1
    var sourceSequence: UInt64 = 1
    var topology: UInt64 = 1
    var policy: UInt64 = 1
    var needsSurvey = false
    var lastIssued: UInt64 = 0
    var lastWindow: UInt64 = 0
    var lastDisplay: UInt64 = 0

    package init(seed: SimScene, writer: SimWriter = .halcyon, retention: Int = 32) throws(SimReason) {
        guard let display = seed.displays.first else { throw .invalidScene }
        guard writer == .halcyon || writer == .reference else { throw .changedWriter }
        guard (1...128).contains(retention) else { throw .capacity }
        session = display.id.session
        epoch = display.id.epoch
        try seed.validate(in: session, epoch: epoch)
        if writer == .reference, seed.windows.contains(where: { $0.mode == .parked }) {
            throw .needsAdoption
        }
        device = SimDevice(seed)
        confirmed = seed
        history = SimHistory(limit: retention)
        self.writer = writer
        lastWindow = seed.windows.lazy.map { $0.id.id.generation }.max() ?? 0
        lastDisplay = seed.displays.lazy.map { $0.id.generation }.max() ?? 0
    }

    package var readback: SimScene { device.readback }
    package var writeCount: UInt64 { device.writes }
    package var snapshot: SimSnapshot { SimSnapshot(status: status, confirmed: confirmed) }

    // Compare every clean row to the independently stored platform image,
    // including its population and display generations. This also verifies an
    // empty workspace without sorting or copying the entire device again.
    package func confirms(_ view: SimSnapshot, covering spaces: Set<SpaceID>) -> Bool {
        guard !spaces.isEmpty, view == snapshot, writer == .halcyon,
            view.status.quality == .verified || view.status.quality == .partial,
            view.uncertainSpaces.isDisjoint(with: spaces),
            !transactions.values.contains(where: \.changesTopology)
        else { return false }
        return device.matches(view.confirmed, excluding: view.uncertainSpaces)
    }

    package func updates(after cursor: SimCursor) -> SimUpdates {
        history.updates(after: cursor, current: fence.cursor)
    }

    var fence: SimFence {
        SimFence(
            cursor: SimCursor(origin: origin, session: session, context: epoch, epoch: ledgerEpoch, sequence: ledgerSequence),
            source: Stamp(epoch: sourceEpoch, sequence: sourceSequence), writer: writer,
            writerGeneration: writerGeneration, topology: topology, policy: policy)
    }

    var status: SimStatus {
        let quality: Quality
        if writer == .blocked {
            quality = .unavailable
        } else if needsSurvey {
            quality = .stale
        } else {
            quality = transactions.isEmpty ? .verified : .partial
        }
        var pending = Set<UInt64>()
        var quarantined: [UInt64: SimReceipt.Outcome] = [:]
        var spaces = Set<SpaceID>()
        for (operation, transaction) in transactions {
            if transaction.outcome == .pending {
                pending.insert(operation)
            } else {
                quarantined[operation] = transaction.outcome
            }
            spaces.formUnion(transaction.spaces)
        }
        return SimStatus(
            fence: fence, pending: pending, quarantined: quarantined, uncertainSpaces: spaces, quality: quality)
    }

    mutating func publish(_ edits: [SimEdit] = []) {
        ledgerSequence += 1
        history.append(SimChange(status: status, displays: confirmed.displays, edits: edits))
    }

    func checkLifetimes(
        from prior: SimScene, to next: SimScene, edits: [SimEdit], adoption: Bool
    ) throws(SimReason) {
        // Retire by generation watermark, never by the reusable platform number.
        var changedProcesses: [UInt64: UInt64] = [:]
        for edit in edits {
            if let after = edit.after {
                if let before = edit.before, before.id == after.id { continue }
                guard (adoption || edit.before == nil), after.id.id.generation > lastWindow else {
                    throw .invalidLifetime
                }
            }
            // Opening one alias and closing another cannot establish a PID
            // restart. Require an independent observation before adoption, in
            // either alias order and even when another scope is quarantined.
            if !adoption, let id = (edit.before ?? edit.after)?.id,
                let birth = changedProcesses.updateValue(id.birth, forKey: id.pid), birth != id.birth
            {
                throw .invalidLifetime
            }
        }
        for display in next.displays {
            guard display.id.generation > lastDisplay || prior.displays.contains(where: { $0.id == display.id })
            else { throw .invalidLifetime }
        }
    }

    mutating func reserveLifetimes(_ displays: [SimDisplay], edits: [SimEdit]) {
        for edit in edits {
            if let after = edit.after { lastWindow = max(lastWindow, after.id.id.generation) }
        }
        for display in displays { lastDisplay = max(lastDisplay, display.id.generation) }
    }

    private func checkIsolation(
        _ edits: [SimEdit], spaces: Set<SpaceID>, changesTopology: Bool
    ) throws(SimReason) {
        guard !transactions.isEmpty else { return }
        guard transactions.count < 32 else { throw .capacity }
        // Permit unrelated owner edits while an agent is stalled. A topology
        // change is global. A logical-only action needs a named scope.
        guard !spaces.isEmpty, !changesTopology else { throw .busy }
        var conflicts = Conflicts()
        var size = confirmed.windows.count
        for edit in edits {
            if edit.before == nil { size += 1 }
            conflicts.add(edit.before)
            conflicts.add(edit.after)
        }
        var count = edits.count
        for pending in transactions.values {
            count += pending.edits.count
            for edit in pending.edits where edit.before == nil { size += 1 }
            guard count <= 2 * SimScene.windowLimit, size <= SimScene.windowLimit else { throw .capacity }
            guard !pending.changesTopology, spaces.isDisjoint(with: pending.spaces),
                !pending.edits.contains(where: { conflicts.includes($0.before) || conflicts.includes($0.after) })
            else { throw .busy }
        }
    }

    package func prepare(
        operation: UInt64, desired: SimScene, against expected: SimFence? = nil, covering: Set<SpaceID> = []
    ) throws(SimReason) -> SimCommand {
        if let expected, expected != fence { throw .stalePlan }
        guard writer == .halcyon else { throw .changedWriter }
        guard !needsSurvey else { throw .sourceGap }
        guard operation > lastIssued else { throw .staleOperation }
        try desired.validate(in: session, epoch: epoch)
        let edits = confirmed.changes(to: desired)
        try checkLifetimes(from: confirmed, to: desired, edits: edits, adoption: false)
        var spaces = Set<SpaceID>()
        for edit in edits {
            if let before = edit.before { spaces.insert(before.space) }
            if let after = edit.after { spaces.insert(after.space) }
        }
        // Navigation to a current or empty slot can advance owner intent
        // without moving any rows. Callers may widen the checked set only.
        if !covering.isEmpty {
            guard covering.count <= 4_096, covering.allSatisfy({ (1...128).contains($0.rawValue.utf8.count) }),
                spaces.isSubset(of: covering)
            else { throw .invalidScene }
            spaces = covering
        }
        let changesTopology = desired.displays != confirmed.displays
        try checkIsolation(edits, spaces: spaces, changesTopology: changesTopology)
        return SimCommand(
            operation: operation, fence: fence, edits: edits, affectedSpaces: spaces,
            changesTopology: changesTopology, before: confirmed, desired: desired)
    }

    private func result(
        _ operation: UInt64, _ outcome: SimReceipt.Outcome, _ reason: SimReason, ack: Bool = false
    ) -> SimReceipt {
        SimReceipt(operation: operation, outcome: outcome, reason: reason, acknowledged: ack, fence: fence)
    }

    // Check a proposal before reserving an uncertain effect. Issue repeats
    // this check at the actual device boundary even after a successful preflight.
    package func refusal(_ command: SimCommand, fault: SimFault = .normal) -> SimReason? {
        let operation = command.operation
        guard command.fence.writerGeneration == writerGeneration, writer == .halcyon else {
            return .changedWriter
        }
        guard command.fence == fence, confirmed == command.before, operation > lastIssued, !needsSurvey else {
            return .stalePlan
        }
        do {
            try checkLifetimes(from: confirmed, to: command.desired, edits: command.edits, adoption: false)
            try checkIsolation(
                command.edits, spaces: command.affectedSpaces, changesTopology: command.changesTopology)
        } catch {
            return error
        }
        if case .partial(let count) = fault {
            guard count >= 0, count < command.edits.count else {
                return .badFault
            }
            guard device.canHoldPrefix(command.edits, count: count) else {
                return .capacity
            }
        }
        guard device.canIssue(command.edits) else {
            return .interference
        }
        return nil
    }

    package mutating func issue(_ command: SimCommand, fault: SimFault = .normal) -> SimReceipt {
        let operation = command.operation
        if let reason = refusal(command, fault: fault) {
            return result(operation, .refused, reason)
        }
        let transaction = SimTransaction(
            fence: fence, edits: command.edits, spaces: command.affectedSpaces,
            nextDisplays: command.desired.displays, changesTopology: command.changesTopology)
        transactions[operation] = transaction
        lastIssued = operation
        reserveLifetimes(transaction.nextDisplays, edits: transaction.edits)
        if case .delay = fault {
            publish()
            return result(operation, .pending, .held)
        }
        return observeIssue(operation, transaction, expected: command.desired, fault: fault)
    }

    private mutating func observeIssue(
        _ operation: UInt64, _ transaction: SimTransaction, expected: SimScene, fault: SimFault
    ) -> SimReceipt {
        var acknowledged = true
        switch fault {
        case .ignore:
            // A nominally successful reply from an app that did nothing.
            break
        case .resizeOnly:
            device.resizeOnly(transaction.edits)
        case .partial(let applied):
            device.apply(transaction.edits, displays: transaction.nextDisplays, count: applied)
        case .normal, .delay, .unobserved, .lostAcknowledgement:
            device.apply(transaction.edits, displays: transaction.nextDisplays, count: transaction.edits.count)
            if case .unobserved = fault {
                transactions[operation]?.outcome = .effectUnknown
                publish()
                return result(operation, .effectUnknown, .lostReadback)
            }
            if case .lostAcknowledgement = fault { acknowledged = false }
        }
        sourceSequence += 1
        var excluded = Set<SpaceID>()
        for (id, other) in transactions where id != operation { excluded.formUnion(other.spaces) }
        guard device.matches(expected, excluding: excluded) else {
            transactions[operation]?.outcome = .diverged
            publish()
            return result(operation, .diverged, .mismatch, ack: acknowledged)
        }
        transactions.removeValue(forKey: operation)
        if transaction.changesTopology { topology += 1 }
        trackParking(transaction.edits)
        confirmed = expected
        publish(transaction.edits)
        return result(operation, .verified, .readbackMatched, ack: acknowledged)
    }

    // Only a disjoint transaction may have committed between issue and readback.
    // Merge just the held edits over those commits. Never restore a stale scene.
    package mutating func settle(_ issue: SimReceipt) -> SimReceipt {
        let operation = issue.operation
        guard issue.outcome == .pending, issue.fence.cursor.origin == origin,
            let transaction = transactions[operation], transaction.outcome == .pending else {
            return result(operation, .refused, .lateResult)
        }
        guard writer == .halcyon, writerGeneration == transaction.fence.writerGeneration,
            policy == transaction.fence.policy, topology == transaction.fence.topology,
            !needsSurvey, device.canIssue(transaction.edits),
            let expected = confirmed.merging(transaction.edits, displays: transaction.nextDisplays),
            (try? expected.validate(in: session, epoch: epoch)) != nil
        else { return abandon(issue) }
        return observeIssue(operation, transaction, expected: expected, fault: .normal)
    }

    package mutating func abandon(_ issue: SimReceipt) -> SimReceipt {
        let operation = issue.operation
        guard issue.outcome == .pending, issue.fence.cursor.origin == origin,
            transactions[operation]?.outcome == .pending else {
            return result(operation, .refused, .lateResult)
        }
        transactions[operation]?.outcome = .effectUnknown
        publish()
        return result(operation, .effectUnknown, .interrupted)
    }
}
