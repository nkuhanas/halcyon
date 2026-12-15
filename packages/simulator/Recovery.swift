import DesktopCore

extension SimExecutor {
    // A reconnect to a display or application has a new resource generation.
    // An injected observation gap changes coverage independently of delivery.
    package mutating func injectSourceGap() {
        sourceSequence += 2
        invalidateSource()
    }

    package mutating func externalChange(to observed: SimScene) throws(SimReason) {
        try observed.validate(in: session, epoch: epoch)
        let prior = readback
        let edits = prior.changes(to: observed)
        try checkLifetimes(from: prior, to: observed, edits: edits, adoption: true)
        if prior.displays != observed.displays { topology += 1 }
        reserveLifetimes(observed.displays, edits: edits)
        device.replaceFromOutside(observed)
        sourceSequence += 1
        invalidateSource()
    }

    private mutating func invalidateSource() {
        needsSurvey = true
        interruptDelayed()
        publish()
    }

    private mutating func interruptDelayed() {
        for (id, transaction) in transactions where transaction.outcome == .pending {
            transactions[id]?.outcome = .effectUnknown
        }
    }

    // A full owner-confirmed adoption is required. Neither silence nor a stale
    // home assignment can authorize a partial inventory.
    package mutating func reseed(_ adoption: SimScene) throws(SimReason) {
        guard writer == .none || writer == .halcyon else { throw .changedWriter }
        guard status.pending.isEmpty else { throw .busy }
        try adoption.validate(in: session, epoch: epoch)
        guard device.matches(adoption) else { throw .needsAdoption }
        let edits = confirmed.changes(to: adoption)
        for edit in edits {
            if let before = edit.before { parking.removeValue(forKey: before.id.id) }
        }
        if confirmed.displays != adoption.displays { topology += 1 }
        sourceEpoch += 1
        sourceSequence = 1
        transactions.removeAll(keepingCapacity: true)
        needsSurvey = false
        confirmed = adoption
        publish(edits)
    }

    package mutating func invalidatePolicy() {
        policy += 1
        interruptDelayed()
        publish()
    }

    // A blocked writer represents a stopped control path with unproved death.
    // A lease counter alone can never turn this into a takeover.
    package mutating func competingWriter() {
        interruptDelayed()
        select(.blocked)
    }

    package mutating func crash() {
        ledgerEpoch += 1
        ledgerSequence = 0
        sourceEpoch += 1
        sourceSequence = 1
        interruptDelayed()
        select(.blocked)
    }

    private mutating func select(_ next: SimWriter) {
        writer = next
        writerGeneration += 1
        publish()
    }

    package mutating func quiesce(generation: UInt64, stopped: Bool) throws(SimReason) {
        guard writerGeneration == generation, writer != .none else { throw .changedWriter }
        interruptDelayed()
        guard stopped else {
            select(.blocked)
            throw .writerUnconfirmed
        }
        select(.none)
    }

    package mutating func acquire(_ next: SimWriter, generation: UInt64) throws(SimReason) {
        guard writerGeneration == generation else { throw .changedWriter }
        guard writer == .none else { throw .writerActive }
        guard next == .reference || next == .halcyon else { throw .changedWriter }
        guard !needsSurvey, transactions.isEmpty, device.matches(confirmed) else { throw .needsAdoption }
        if next == .reference, confirmed.windows.contains(where: { $0.mode == .parked }) {
            throw .needsAdoption
        }
        select(next)
    }

    // Save the last positively identified visible state for deliberately parked
    // windows. A masked sibling or suspended allocation has different semantics.
    mutating func trackParking(_ edits: [SimEdit]) {
        for edit in edits {
            guard let before = edit.before else { continue }
            if edit.after?.mode != .parked {
                parking.removeValue(forKey: before.id.id)
            } else if before.visibility == .visible {
                parking[before.id.id] = before
            }
        }
    }

    private func rollbackEdits() throws(SimReason) -> [SimEdit] {
        var edits: [SimEdit] = []
        for row in confirmed.windows where row.mode == .parked {
            guard let saved = parking[row.id.id], saved.id == row.id,
                row.visibility == .hidden, let display = saved.display,
                confirmed.displays.contains(display)
            else { throw .needsAdoption }
            edits.append(SimEdit(before: row, after: saved))
        }
        return edits
    }

    // Recovery is synchronous and exclusive. Unexpected state holds the domain
    // at zero writers. Reversible partial writes can be compensated without
    // closing anything, resurrecting a process or reviving a lost allocation.
    package mutating func recover(to successor: SimWriter = .halcyon) throws(SimReason) {
        guard successor == .halcyon || successor == .reference else { throw .changedWriter }
        guard writer == .none || writer == .halcyon else { throw .writerUnconfirmed }
        guard status.pending.isEmpty else { throw .busy }
        if writer == .halcyon { try quiesce(generation: writerGeneration, stopped: true) }
        guard !needsSurvey, device.displays == confirmed.displays,
            transactions.values.allSatisfy({ device.canRestore($0.edits) })
        else { throw .needsAdoption }
        let edits = successor == .reference ? try rollbackEdits() : []
        guard let rescued = confirmed.merging(edits, displays: confirmed.displays) else {
            throw .needsAdoption
        }
        try rescued.validate(in: session, epoch: epoch)
        select(.rescue)
        for id in transactions.keys.sorted() {
            if let transaction = transactions[id] { device.restore(transaction.edits) }
        }
        guard device.matches(confirmed) else {
            select(.none)
            throw .needsAdoption
        }
        device.apply(edits, displays: rescued.displays, count: edits.count)
        guard device.matches(rescued) else {
            select(.none)
            throw .needsAdoption
        }
        sourceSequence += 1
        transactions.removeAll(keepingCapacity: true)
        trackParking(edits)
        confirmed = rescued
        publish(edits)
        select(.none)
        try acquire(successor, generation: writerGeneration)
    }
}
