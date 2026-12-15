import Delegation
import Foundation

private func credentials() throws {
    let owner = try Owner()
    let agent = try owner.child()
    let wrong = try owner.child()
    guard let id = agent.connection else { throw Problem("missing connection") }
    guard case .denied = try owner.send(.prepare(connection: id, expectedPID: wrong.pid, seat: .primary)) else {
        throw Problem("wrong peer PID accepted")
    }
    try agent.request(.projection, expecting: .denied)
    try agent.request(.arrange, expecting: .denied)
    let permit = try owner.prepare(agent, .primary)
    let alternate = try owner.prepare(wrong, .reader(2))
    // Same signed executable and exact secret in the wrong process. Repeat
    // after enrollment with a modified copy of each binding dimension.
    try wrong.request(.redeem(permit), expecting: .denied)
    try agent.request(.redeem(alternate), expecting: .denied)
    try agent.request(.redeem(Permit(binding: permit.binding, nonce: UUID())), expecting: .denied)
    let encoded = try JSONEncoder().encode(permit.binding)
    guard let fields = try JSONSerialization.jsonObject(with: encoded) as? [String: Any] else {
        throw Problem("unexpected enrollment record")
    }
    for field in fields.keys {
        var corrupt = fields
        switch field {
        case "connection", "broker": corrupt[field] = UUID().uuidString
        case "windows":
            corrupt[field] = Array(permit.binding.windows.dropLast()).map {
                ["generation": $0.generation, "pid": $0.pid, "birth": $0.birth]
            }
        default:
            if fields[field] is String { corrupt[field] = "Other" } else { corrupt[field] = 999_999 }
        }
        let changed = try JSONDecoder().decode(Binding.self, from: JSONSerialization.data(withJSONObject: corrupt))
        try agent.request(.redeem(Permit(binding: changed, nonce: permit.nonce)), expecting: .denied)
    }
    try agent.request(.projection, expecting: .denied)
    try agent.request(.redeem(permit), expecting: .accepted)
    try agent.request(.redeem(permit), expecting: .denied)
    guard case .denied = try owner.send(.install(permit)) else { throw Problem("owner proof reused") }
    try wrong.request(.redeem(alternate), expecting: .accepted)
    try wrong.request(.arrange, expecting: .denied)
    try wrong.request(.widget("unavailable"), expecting: .denied)
    let before = try owner.audit()
    for action in [AgentAction.focus, .type, .pointer, .clipboard, .capture, .activate] {
        try agent.request(.global(action), expecting: .denied)
    }
    let after = try owner.audit()
    try expect(
        before.confirmedWrites == after.confirmedWrites && after.reservations == 0
            && after.receipts.isEmpty && after.primaryInputs == 0 && before.selected == after.selected,
        "unsupported authority leaked")
    guard case .rows(_, let cursor?) = try agent.request(.subscribe) else { throw Problem("missing stream") }
    for _ in 0..<9 { try agent.proposal(.increment, "verified") }
    try agent.request(.replay(cursor), expecting: .gap)
    try agent.request(.replay(cursor), expecting: .gap)
    guard case .rows(let seed, let fresh?) = try agent.request(.subscribe),
        seed.first?.revision == 10 && fresh != cursor
    else { throw Problem("missing fresh seed") }
    try agent.request(.replay(cursor), expecting: .denied)
    try agent.request(.replay(fresh), expecting: .changes([], resume: fresh))
    try owner.command(.revoke)
    try owner.finish()
}

private func expiry() throws {
    let owner = try Owner()
    let agent = try owner.child()
    let lease = try owner.enroll(agent, .primary)
    for _ in 1..<lease.binding.expires { try owner.command(.step) }
    try agent.proposal(.arrange, "verified")
    try owner.command(.suppressModelReadback)
    try agent.proposal(.increment, "issued")
    try agent.proposal(.queueResize, "queued")
    let before = try owner.audit()
    try expect(before.tick == 99 && before.active && before.unresolved == 2, "expiry too early")
    try owner.command(.step)
    let after = try owner.audit()
    try expect(
        after.tick == 100 && !after.active && !after.widget && after.connections == 0
            && after.reservations == 0 && after.primaryInputs == 0
            && after.receipts == ["verified", "effectUnknown", "cancelled"], "expiry equality")
    guard case .closed = try agent.run(.request(.projection)) else { throw Problem("expired response escaped") }
    try owner.command(.recover)
    try expect(try owner.audit().quarantine == 0, "expired hold")
    try owner.finish()
}

private func interruption() throws {
    let owner = try Owner()
    let agent = try owner.child()
    try owner.enroll(agent, .primary)
    try agent.proposal(.arrange, "verified")
    try owner.command(.suppressModelReadback)
    try agent.proposal(.increment, "issued")
    try agent.proposal(.queueResize, "queued")
    try agent.start(.die)
    try expect(agent.child.join(), "client death not observed")
    let after = try owner.until { $0.connections == 0 }
    try expect(
        !after.active && !after.widget && after.unresolved == 0 && after.quarantine == 1
            && after.receipts == ["verified", "effectUnknown", "cancelled"], "failed disconnect isolation")
    try owner.command(.recover)
    let another = try owner.child()
    for malformed in [ClientJob.tornRequest, .replayRequest] {
        if case .replayRequest = malformed { try another.connect(owner.launch) }
        try owner.enroll(another, .primary)
        guard case .closed = try another.run(malformed) else { throw Problem("malformed frame accepted") }
        let cut = try owner.until { !$0.active }
        try expect(
            cut.receipts == after.receipts && cut.quarantine == 0 && cut.connections == 0,
            "stale or partial issue")
    }
    try another.connect(owner.launch)
    let old = try owner.enroll(another, .primary)
    try owner.crash()
    guard case .closed = try another.run(.request(.projection)) else { throw Problem("output after broker death") }
    try owner.finish()
    let restarted = try Owner()
    let fresh = try restarted.child()
    let next = try restarted.prepare(fresh, .primary)
    try expect(old.binding.broker != next.binding.broker, "reused broker incarnation")
    try fresh.request(.redeem(old), expecting: .denied)
    try fresh.request(.redeem(next), expecting: .accepted)
    try fresh.proposal(.arrange, "verified")
    try restarted.finish()
}

func pressureBarrier() throws {
    let owner = try Owner()
    let agent = try owner.child()
    let stalled = try owner.child()
    let reader = try owner.child()
    try owner.enroll(agent, .primary)
    let slow = try owner.enroll(stalled, .reader(12))
    try owner.enroll(reader, .reader(2))
    _ = try stalled.run(.stall)
    _ = try owner.until { $0.blockedWriters == 1 }
    _ = try reader.run(.runTraffic(reader: 2))
    try agent.proposal(.arrange, "verified")
    try agent.proposal(.queueResize, "queued")
    for _ in 1...20 { try owner.command(.input) }
    try owner.command(.revoke)
    let cut = try owner.audit()
    try expect(
        !cut.active && cut.reservations == 0 && cut.delivered == 20 && cut.blockedWriters == 1
            && cut.receipts == ["verified", "cancelled"], "owner delayed by stalled sender")
    try owner.command(.disconnect(slow.binding.connection))
    guard case .closed = try stalled.run(.drain) else { throw Problem("partial projection completed") }
    guard case .traffic(let sample) = try reader.run(.stopTraffic), sample.count > 0 else {
        throw Problem("no independent reader progress")
    }
    try owner.finish()
}

private func reconcileWhileConnected() throws {
    let owner = try Owner()
    let agent = try owner.child()
    try owner.enroll(agent, .primary)
    try agent.proposal(.arrange, "verified")
    guard case .rows(_, let cursor?) = try agent.request(.subscribe) else { throw Problem("missing seed") }
    try owner.command(.suppressModelReadback)
    let uncertain = try agent.proposal(.increment, "issued")
    let queued = try agent.proposal(.queueResize, "queued")
    try owner.command(.recover)
    try agent.request(.lookup(uncertain), expecting: .receipt(uncertain, status: "effectUnknown"))
    try agent.request(.lookup(queued), expecting: .receipt(queued, status: "cancelled"))
    guard case .changes(let updates, _) = try agent.request(.replay(cursor)),
          updates.count == 1, updates[0].first?.revision == 2 else { throw Problem("recovery update missing") }
    try agent.request(.projection, expecting: .rows(updates[0], cursor: nil))
    try agent.proposal(.increment, "verified")
    try agent.proposal(.arrange, "verified")
    let state = try owner.audit()
    try expect(state.quarantine == 0 && state.reservations == 0 && state.unresolved == 0,
               "new work could not settle on the same scope")
    try owner.command(.revoke)
    try owner.finish()
}

// Pending work has independent retention. Newer terminal receipts must
// never evict a cancellation capability that the broker can still honor.
private func cancellationAfterHistoryPressure() throws {
    let owner = try Owner()
    let agent = try owner.child()
    try owner.enroll(agent, .primary)
    let original = try agent.proposal(.arrange, "verified")
    let pending = try agent.proposal(.queueResize, "queued")
    for _ in 0..<DelegationBroker.retryLimit { try agent.proposal(.increment, "verified") }
    try agent.request(.lookup(original), expecting: .denied)
    try agent.request(.lookup(pending), expecting: .receipt(pending, status: "queued"))
    try agent.request(.cancel(pending), expecting: .receipt(pending, status: "cancelled"))
    let cut = try owner.audit()
    try expect(cut.reservations == 0 && cut.unresolved == 0, "history evicted cancellation")
    try owner.command(.revoke)
    try owner.finish()
}

private func retiredFault() throws {
    for expire in [false, true] {
        let owner = try Owner()
        let agent = try owner.child()
        let lease = try owner.enroll(agent, .primary)
        try owner.command(.suppressModelReadback)
        if expire {
            for _ in 1...lease.binding.expires { try owner.command(.step) }
        } else {
            try owner.command(.secondary)
            try owner.command(.secondary)
        }
        let next = try owner.child()
        try owner.enroll(next, .primary)
        try next.proposal(.increment, "verified")
        try owner.command(.revoke)
        guard case .denied = try owner.send(.suppressModelReadback) else {
            throw Problem("fault armed without a grant")
        }
        try owner.finish()
    }
}

func negatives() throws {
    try retiredFault()
    try cancellationAfterHistoryPressure()
    try reconcileWhileConnected()
    try credentials()
    try expiry()
    try interruption()
    try pressureBarrier()
    print("PASS IPC · wrong peer, replay, expiry, disconnect, process death, partial frames and backpressure")
}
