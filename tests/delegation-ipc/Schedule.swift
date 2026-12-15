import Foundation
import OfflineDesktop

extension Agent {
    @discardableResult
    func proposal(_ operation: AgentRequest, _ status: String) throws -> UUID {
        guard case .receipt(let handle, let observed) = try request(operation), status == observed else {
            throw Problem("wrong proposal outcome, expected \(status)")
        }
        return handle
    }
}

private func compare(_ control: DesktopSession, _ state: Audit, _ tick: Int) throws {
    let cut = control.scene
    let frames = cut.displays[0].windows.flatMap { [$0.frame.x, $0.frame.y, $0.frame.width, $0.frame.height] }
    try expect(
        state.tick == tick && state.primaryInputs == tick && state.delivered == tick
            && state.delivered == cut.inputs.delivered && state.primaryInputs == cut.displays[0].windows[0].inputs,
        "delivery drift at \(tick)")
    try expect(
        state.selected == cut.selectedWindow && state.slot == cut.selectedSlot && state.geometry == frames,
        "attention or placement drift at \(tick)")
    try expect(state.complete && state.lateSends == 0, "lost readback or stale dispatch at \(tick)")
}

// Owner, broker and both clients are different OS processes. The control
// uses the very same sandbox reducer without an allocation. No implicit
// playback or connection traffic can satisfy an owner delivery assertion.
func schedule(trace: Bool) throws {
    let owner = try Owner()
    let agent = try owner.child()
    let other = try owner.child()
    let first = try owner.enroll(agent, .primary)
    try owner.enroll(other, .reader(1))
    try expect(first.binding.attachment == 2 && first.binding.expires == 100, "first grant changed")
    guard case .rows(let rows, let token?) = try agent.request(.subscribe),
        rows.map(\.window) == [11, 12, 13]
    else { throw Problem("unscoped snapshot") }
    try agent.request(.projection, expecting: .rows(rows, cursor: nil))
    try agent.request(.replay(token), expecting: .changes([], resume: token))
    var control = DesktopSession()
    var prior = UUID()
    var queued = UUID()
    var writes: UInt64 = 0
    for tick in 1...120 {
        control.send(.next)
        try owner.command(.step)
        if tick == 26 || tick == 90 { try owner.command(.revoke) }
        control.send(.ownerInput)
        try owner.command(.input)
        switch tick {
        case 1: try agent.request(.widget("Fixture task"), expecting: .accepted)
        case 5:
            let firstLayout = try agent.proposal(.arrange, "verified")
            try agent.request(.lookup(firstLayout), expecting: .receipt(firstLayout, status: "verified"))
        case 12: try agent.request(.global(.focus), expecting: .denied)
        case 15:
            try owner.command(.suppressModelReadback)
            prior = try agent.proposal(.increment, "issued")
        case 22:
            queued = try agent.proposal(.queueResize, "queued")
            writes = try owner.audit().confirmedWrites
        case 23, 24:
            try expect(try owner.audit().confirmedWrites == writes, "held layout reached sink")
        case 25:
            try owner.command(.holdOutput(first.binding.connection))
            try agent.start(.fragment)
            _ = try owner.until { $0.heldFrames == 1 }
        case 26:
            guard case .numbers(1) = try agent.result() else { throw Problem("revoked suffix escaped") }
            writes = try owner.audit().confirmedWrites
        case 28: try owner.command(.lateCallback)
        case 32:
            try other.request(.replay(token), expecting: .denied)
            try other.request(.lookup(prior), expecting: .denied)
            try other.request(.lookup(UUID()), expecting: .denied)
            try other.request(.cancel(queued), expecting: .denied)
        case 40, 54: try owner.command(.secondary)
        case 61:
            guard case .report(let report) = try owner.send(.report) else { throw Problem("missing accounting") }
            try expect(
                report.offered == 5 && report.denied == 2 && report.admitted == 3
                    && report.verified == 1 && report.unknown == 1 && report.cancelled == 1
                    && report.unresolved == 0, "incorrect terminal accounting")
            try owner.command(.recover)
            try expect(try owner.audit().quarantine == 0, "recovery did not clear the hold")
            try agent.connect(owner.launch)
            let fresh = try owner.prepare(agent, .primary)
            try expect(
                fresh.binding.attachment > first.binding.attachment
                    && fresh.binding.attempt > first.binding.attempt && fresh.binding.grant > first.binding.grant
                    && fresh.binding.connection != first.binding.connection, "unchanged authority")
            try agent.request(.redeem(first), expecting: .denied)
            try agent.request(.redeem(fresh), expecting: .accepted)
            try agent.request(.replay(token), expecting: .denied)
            try agent.request(.lookup(prior), expecting: .denied)
        case 62:
            guard case .rows(let seed, let cursor?) = try agent.request(.subscribe),
                seed.first?.window == 11, seed.first?.revision == 2, token != cursor
            else {
                throw Problem("bad new enrollment")
            }
            try agent.request(.projection, expecting: .rows(seed, cursor: nil))
            try agent.request(.projection, expecting: .rows(seed, cursor: nil))
            try agent.proposal(.increment, "verified")
            guard case .rows(let fresh, _) = try agent.request(.projection), fresh.first?.revision == 3 else {
                throw Problem("stale scoped projection cache")
            }
            guard case .changes(let updates, let resume) = try agent.request(.replay(cursor)),
                updates.count == 1, updates[0].first?.revision == 3
            else {
                throw Problem("new operation not independently confirmed")
            }
            try expect(resume != cursor, "replay did not advance")
            try agent.request(.replay(resume), expecting: .changes([], resume: resume))
            try agent.request(.replay(cursor), expecting: .denied)
        case 63: try agent.proposal(.arrange, "verified")
        case 65:
            let held = try agent.proposal(.queueResize, "queued")
            try agent.request(.cancel(held), expecting: .receipt(held, status: "cancelled"))
            try agent.request(.lookup(held), expecting: .receipt(held, status: "cancelled"))
        default: break
        }
        let state = try owner.audit()
        try compare(control, state, tick)
        let active = tick < 26 || (61..<90).contains(tick)
        try expect(state.active == active && state.widget == active, "widget lifetime at \(tick)")
        if tick == 25 {
            try expect(
                state.receipts == ["verified", "issued", "queued"] && state.unresolved == 2,
                "missing reservations")
        }
        if (26...60).contains(tick) {
            try expect(
                state.receipts == ["verified", "effectUnknown", "cancelled"] && state.quarantine == 1
                    && state.reservations == 0 && state.unresolved == 0 && state.droppedSuffixes == 1,
                "lost uncertain result at \(tick)")
            if tick < 40 { try expect(state.confirmedWrites == writes, "late issue") }
        }
        if tick >= 65 {
            try expect(
                state.receipts == ["verified", "effectUnknown", "cancelled", "verified", "verified", "cancelled"]
                    && state.quarantine == 0 && state.unresolved == 0, "history rewritten after recovery")
        }
        if trace && [5, 12, 15, 22, 25, 26, 28, 40, 54, 61, 62, 65, 90, 120].contains(tick) {
            print(
                "turn=\(tick) delivered=\(state.delivered) widget=\(state.widget) unresolved=\(state.unresolved) quarantine=\(state.quarantine) receipts=\(state.receipts.joined(separator: ","))"
            )
        }
    }
    try expect(try owner.audit().connections == 0, "retained connections")
    try owner.finish()
    print(
        "PASS IPC · 120/120 owner deliveries · four processes · grant fenced, late result, recovery and fresh edit"
    )
}
