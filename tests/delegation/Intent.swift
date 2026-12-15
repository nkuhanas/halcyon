import Delegation
import DesktopCore

private func half(_ x: Int, _ width: Int, floating: Bool = false) -> LeasePlacement {
    LeasePlacement(x: x, y: 34, width: width, height: 500, visible: true, floating: floating)
}

private func split(
    _ numerator: Int, _ denominator: Int, _ width: Int, reversed: Bool = false, float: Bool = false
) -> LeaseIntent {
    var changes: [LeaseWindow: LeaseChange] = [:]
    for row in reversed ? [y, x] : [x, y] {
        changes[row] =
            row == x
            ? LeaseChange(before: half(0, 500), after: half(0, width))
            : LeaseChange(before: half(500, 500), after: half(width, 1000 - width, floating: float))
    }
    return .resize(x, numerator: numerator, denominator: denominator, changes: changes)
}

func intentCases() throws {
    var broker = DelegationBroker(login: login)
    let channel = try enroll(&broker)
    let initial = split(40, 100, 400)
    let exact = split(2, 5, 400, reversed: true)
    let changed = [
        split(60, 100, 600), split(60, 100, 400), split(40, 100, 401), split(40, 100, 400, float: true),
    ]
    var writes = 0
    func offer(_ key: UInt64, _ intent: LeaseIntent, revision: UInt64 = 1, deadline: UInt64 = 70) -> LeaseOffer {
        broker.offer(channel, key: key, intent: intent, targets: [x, y], revision: revision, deadline: deadline)
    }
    let id = try admission(offer(1, initial))
    try expect(offer(1, exact) == .duplicate(id))
    for other in changed { try expect(offer(1, other) == .denied(.intentConflict)) }
    try expect(offer(1, exact, revision: 2) == .denied(.intentConflict))
    try expect(offer(1, exact, deadline: 71) == .denied(.intentConflict))
    try expect(
        broker.dispatch(
            channel, id: id, current: scope(), revision: 1, touching: [y, x],
            performing: exact, observedAt: initialCut
        ) { writes += 2 })
    try expect(broker.verify(channel, id: id, current: scope(), observedRevision: 2))
    try expect(offer(1, exact) == .duplicate(id))
    try expect(broker.lookup(channel, id: id)?.status == .verified)
    try expect(
        !broker.dispatch(
            channel, id: id, current: scope(), revision: 1, touching: [x, y],
            performing: initial, observedAt: initialCut
        ) { writes += 2 })
    for (index, other) in changed.enumerated() {
        try expect(offer(1, other) == .denied(.intentConflict))
        let queued = try admission(offer(UInt64(index + 2), initial))
        try expect(
            !broker.dispatch(
                channel, id: queued, current: scope(), revision: 1, touching: [x, y],
                performing: other, observedAt: initialCut
            ) { writes += 2 })
        try expect(broker.lookup(channel, id: queued)?.reason == .intentConflict)
        try expect(broker.lookup(channel, id: queued)?.status == .cancelled)
    }
    for invalid in [LeaseIntent.request(.layout), split(1, 0, 400), split(-1, 5, 400), move([x])] {
        try expect(offer(9, invalid) == .denied(.denied))
    }
    try expect(writes == 2 && broker.reservations == 0)
    try checkAccounting(broker)
    try modelIntent()
    try recoveryCases()
    print("PASS intent · equivalent retries, ratio, complete placement, model bytes and independent recovery")
}

private func modelIntent() throws {
    var broker = DelegationBroker(login: login)
    let channel = try enroll(&broker)
    var payload: [UInt8] = [0, 3, 8, 255]
    let original = LeaseIntent.editModel(.replace(payload))
    func request(_ key: UInt64, _ edit: LeaseModelEdit) -> LeaseOffer {
        broker.offer(channel, key: key, intent: .editModel(edit), targets: [x], revision: 6)
    }
    try expect(request(1, .replace([UInt8](repeating: 0, count: 1025))) == .denied(.denied))
    let id = try admission(request(1, .replace(payload)))
    payload.reverse()
    try expect(request(1, .replace(payload)) == .denied(.intentConflict))
    try expect(request(1, .increment) == .denied(.intentConflict))
    try expect(request(1, .replace(payload.reversed())) == .duplicate(id))
    var calls = 0
    try expect(
        !broker.dispatch(
            channel, id: id, current: scope(), revision: 6, touching: [x],
            performing: .editModel(.replace(payload)), observedAt: initialCut
        ) { calls += 1 })
    let issued = try admission(request(2, .replace(payload.reversed())))
    try expect(
        broker.dispatch(
            channel, id: issued, current: scope(), revision: 6, touching: [x],
            performing: original, observedAt: initialCut
        ) { calls += 1 })
    try expect(calls == 1 && broker.markUnknown(channel, id: issued))
    let client = try require(broker.lookup(channel, id: issued))
    // Fixed client shape. Neither owner nor client records contain an intent.
    try expect(
        Set(Mirror(reflecting: client).children.compactMap(\.label)) == ["action", "key", "status", "reason"])
    for record in broker.receipts {
        try expect(
            !Mirror(reflecting: record).children.contains { $0.value is LeaseIntent || $0.value is [UInt8] })
    }
    for invalid in [
        LeaseEvidence.model(observedAt: freshCut, revision: 7),
        .model(observedAt: freshCut, revision: 7, replacement: payload),
        .model(observedAt: freshCut, revision: 8, replacement: payload.reversed()),
    ] {
        try expect(!broker.reconcile(channel, id: issued, action: .editModel, target: x, evidence: invalid))
    }
    try expect(
        broker.reconcile(
            channel, id: issued, action: .editModel, target: x,
            evidence: .model(observedAt: freshCut, revision: 7, replacement: payload.reversed())))
    try expect(broker.quarantined == 0)
    try checkAccounting(broker)
}

private func recoveryCases() throws {
    var broker = DelegationBroker(login: login)
    let initial = split(40, 100, 400)
    let retired = try enroll(&broker)
    let held = try admission(broker.offer(retired, key: 1, intent: initial, targets: [x, y], revision: 80))
    try expect(
        broker.dispatch(
            retired, id: held, current: scope(), revision: 80, touching: [x, y],
            performing: initial, observedAt: initialCut
        ) {})
    try expect(broker.revoke(retired))
    try expect(broker.quarantined == 2 && broker.reservations == 0)
    let renewed = try enroll(&broker)
    // A hold outlives both the retry window and the global audit ring.
    let decoy = try enroll(&broker, 1)
    for key in 1...UInt64(DelegationBroker.historyLimit + 1) {
        let id = try admission(
            broker.offer(
                decoy, key: key, intent: .editModel(.increment), targets: [window(13)],
                revision: 1))
        try expect(broker.cancel(decoy, id: id))
    }
    try expect(!broker.receipts.contains { $0.id == held })
    let restored = LeaseEvidence.layout(observedAt: freshCut, placement: half(0, 500))
    try expect(
        broker.recoveryBlocker(retired, id: held, action: .layout, target: x, evidence: nil) == .readbackMissing)
    try expect(!broker.reconcile(renewed, id: held, action: .layout, target: x, evidence: restored))
    try expect(!broker.reconcile(retired, id: held + 1, action: .layout, target: x, evidence: restored))
    try expect(!broker.reconcile(retired, id: held, action: .editModel, target: x, evidence: restored))
    try expect(
        !broker.reconcile(retired, id: held, action: .layout, target: window(11, birth: 7), evidence: restored))
    for wrong in [
        LeaseEvidence.layout(observedAt: initialCut, placement: half(0, 500)),
        .layout(observedAt: Stamp(epoch: 2, sequence: 900), placement: half(0, 500)),
        .layout(observedAt: freshCut, placement: half(0, 499)),
        .model(observedAt: freshCut, revision: 81),
    ] {
        try expect(!broker.reconcile(retired, id: held, action: .layout, target: x, evidence: wrong))
    }
    try expect(broker.quarantined == 2)
    try expect(broker.reconcile(retired, id: held, action: .layout, target: x, evidence: restored))
    try expect(!broker.reconcile(retired, id: held, action: .layout, target: x, evidence: restored))
    try expect(broker.quarantined == 1)
    try expect(
        broker.offer(renewed, key: 1, intent: initial, targets: [x, y], revision: 80) == .denied(.quarantined))
    try expect(
        broker.reconcile(
            retired, id: held, action: .layout, target: y,
            evidence: .layout(observedAt: freshCut, placement: half(400, 600))))
    let replacement = split(60, 100, 600)
    let next = try admission(broker.offer(renewed, key: 1, intent: replacement, targets: [x, y], revision: 80))
    try expect(next != held && !broker.active(retired) && broker.quarantined == 0)
    try expect(
        broker.dispatch(
            renewed, id: next, current: scope(), revision: 80, touching: [x, y],
            performing: replacement, observedAt: freshCut
        ) {})
    try expect(broker.verify(renewed, id: next, current: scope(), observedRevision: 81))
    try expect(broker.totals.unknown == 1 && broker.totals.verified == 1)
    try checkAccounting(broker)
}
