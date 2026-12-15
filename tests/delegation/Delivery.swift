import Delegation
import DesktopCore

func replayCases() throws {
    var broker = DelegationBroker(login: login)
    let a = try enroll(&broker)
    let b = try enroll(&broker, 1)
    let lease = scope()
    let other = scope(1)
    var models = [owner: UInt64(901), x: 11, y: 12, window(13): 13, window(14): 14]
    try expect(broker.publish(a, current: lease, models: models))
    try expect(broker.publish(b, current: other, models: models))
    let aSeed = try require(broker.subscribe(a))
    let bSeed = try require(broker.subscribe(b))
    try expect(broker.subscribe(a) == nil)
    try expect(aSeed.projection.rows.map(\.modelRevision) == [11, 12])
    try expect(bSeed.projection.rows.map(\.modelRevision) == [13, 14])
    for i in UInt64(1)...128 {
        models[owner] = i
        try expect(broker.publish(a, current: lease, models: models))
    }
    guard case .changes(let unchanged) = broker.replay(a, after: aSeed.cursor), unchanged.isEmpty,
        case .denied = broker.replay(a, after: bSeed.cursor)
    else { throw Failure("scope of projection or sequence changed") }
    try expect(broker.updateWidget(a, text: "one"))
    try expect(!broker.updateWidget(a, text: "two") && broker.widget(b) == nil)
    broker.advance(to: 1)
    try expect(!broker.updateWidget(a, text: String(repeating: "é", count: 8193)))
    try expect(broker.updateWidget(a, text: String(repeating: "é", count: 8192)))
    var backlog: [FrameTicket] = []
    for _ in 1...4 { backlog.append(try require(broker.beginEncoding(a))) }
    try expect(broker.beginEncoding(a) == nil)
    for ticket in backlog.reversed() {
        try expect(broker.finishEncoding(a, ticket: ticket))
        try expect(!broker.finishEncoding(a, ticket: ticket))
    }
    try expect(broker.send(a, ticket: backlog[3], limit: 32) == nil)
    try expect(broker.send(b, ticket: backlog[0], limit: 32) == nil)
    for ticket in backlog {
        let first = try require(broker.send(a, ticket: ticket, limit: 3))
        let rest = try require(broker.send(a, ticket: ticket, limit: .max))
        try expect(String(decoding: first + rest, as: UTF8.self) == "0\n11 6 11\n12 6 12\n")
    }
    try expect(broker.pendingFrames == 0 && broker.queuedBytes == 0)
    let held = try require(broker.beginEncoding(a))
    for n in UInt64(1)...8 {
        models[x] = n + 11
        try expect(broker.publish(a, current: lease, models: models))
    }
    guard case .changes(let replay) = broker.replay(a, after: aSeed.cursor),
        replay.map(\.cursor.sequence) == Array(1...8)
    else { throw Failure("incorrect stream retention") }
    models[x] = 20
    try expect(broker.publish(a, current: lease, models: models))
    try expect(!broker.finishEncoding(a, ticket: held))
    guard case .gap = broker.replay(a, after: aSeed.cursor),
        case .gap = broker.replay(a, after: replay[7].cursor)
    else { throw Failure("missing sticky gap") }
    try expect(!broker.finishEncoding(a, ticket: held) && broker.beginEncoding(a) == nil)
    let fresh = try require(broker.subscribe(a))
    try expect(fresh.cursor.sequence == 0 && fresh.projection.rows.first?.modelRevision == 20)
    guard case .denied = broker.replay(a, after: aSeed.cursor),
        case .changes(let current) = broker.replay(a, after: fresh.cursor), current.isEmpty
    else { throw Failure("invalid seed") }
    let started = try require(broker.beginEncoding(a))
    try expect(broker.finishEncoding(a, ticket: started))
    try expect(broker.send(a, ticket: started, limit: 1)?.count == 1)
    for n in UInt64(10)...18 {
        models[x] = n + 11
        try expect(broker.publish(a, current: lease, models: models))
    }
    try expect(broker.send(a, ticket: started, limit: 2) == nil)
    guard case .denied = broker.replay(a, after: fresh.cursor) else {
        throw Failure("partial stream not closed")
    }
    try expect(!broker.active(a) && broker.widget(a) == nil && broker.projection(a) == nil)
    try expect(broker.send(a, ticket: started, limit: 32) == nil)
    try expect(broker.active(b) && broker.projection(b) == bSeed.projection)
    models[window(13)] = nil
    try expect(!broker.publish(b, current: other, models: models) && broker.projection(b) == nil)
    try expect(broker.activeCount == 0 && broker.pendingFrames == 0)
    let replacement = try enroll(&broker)
    try expect(broker.publish(replacement, current: lease, models: models))
    models[x] = 1
    try expect(!broker.publish(replacement, current: lease, models: models))
    try expect(!broker.active(replacement) && broker.projection(replacement) == nil)
    print(
        "PASS feed · filtered seeds, independent cursors, guessed and stale replay, gap, reseed, backlog and fragment fence"
    )
}

func reservationCases() throws {
    var broker = DelegationBroker(login: login)
    let a = try enroll(&broker)
    let lease = scope()
    var calls = 0
    let op = try admission(broker.offer(a, key: 1, intent: .editModel(.increment), targets: [x], revision: 1))
    try expect(broker.offer(a, key: 1, intent: move([x]), targets: [x], revision: 1) == .denied(.intentConflict))
    try expect(
        broker.offer(a, key: 1, intent: .editModel(.increment), targets: [y], revision: 1)
            == .denied(.intentConflict))
    try expect(
        broker.offer(a, key: 1, intent: .editModel(.increment), targets: [x], revision: 1) == .duplicate(op))
    try expect(
        broker.dispatch(
            a, id: op, current: lease, revision: 1, touching: [x], performing: .editModel(.increment),
            observedAt: initialCut
        ) {
            calls += 1
        })
    try expect(broker.offer(a, key: 2, intent: move([x]), targets: [x], revision: 1) == .denied(.busy))
    try expect(broker.acknowledge(a, id: op))
    try expect(!broker.acknowledge(a, id: op) && broker.receipts.first?.status == .issued)
    try expect(broker.markUnknown(a, id: op))
    try expect(!broker.markUnknown(a, id: op))
    try expect(
        broker.offer(a, key: 1, intent: .editModel(.increment), targets: [x], revision: 1) == .duplicate(op))
    try expect(
        !broker.dispatch(
            a, id: op, current: lease, revision: 1, touching: [x], performing: .editModel(.increment),
            observedAt: initialCut
        ) {
            calls += 1
        })
    try expect(broker.offer(a, key: 2, intent: move([x]), targets: [x], revision: 1) == .denied(.quarantined))
    try expect(broker.revoke(a))
    let renewed = try enroll(&broker)
    try expect(broker.lookup(renewed, id: op) == nil)
    try expect(
        broker.offer(renewed, key: op, intent: .editModel(.increment), targets: [x], revision: 1)
            == .denied(.staleKey))
    try expect(
        broker.offer(renewed, key: 1, intent: .editModel(.increment), targets: [x], revision: 1)
            == .denied(.quarantined))
    try expect(
        !broker.reconcile(
            a, id: op, action: .editModel, target: window(11, birth: 7),
            evidence: .model(observedAt: freshCut, revision: 2)))
    try expect(
        !broker.reconcile(
            a, id: op, action: .editModel, target: x, evidence: .model(observedAt: freshCut, revision: 1)))
    try expect(
        broker.reconcile(
            a, id: op, action: .editModel, target: x, evidence: .model(observedAt: freshCut, revision: 2)))
    let held = try admission(broker.offer(renewed, key: 1, intent: move([x]), targets: [x], revision: 2))
    for k in UInt64(2)...UInt64(DelegationBroker.historyLimit * 2) {
        let next = try admission(
            broker.offer(renewed, key: k, intent: .editModel(.increment), targets: [y], revision: k))
        try expect(broker.cancel(renewed, id: next))
    }
    try expect(broker.receipts.count == DelegationBroker.historyLimit + 1)
    try expect(broker.lookup(renewed, id: held)?.status == .queued)
    try expect(
        broker.offer(renewed, key: 2, intent: .editModel(.increment), targets: [y], revision: 2)
            == .denied(.staleKey))
    try expect(broker.cancel(renewed, id: held))
    try expect(broker.receipts.count == DelegationBroker.historyLimit)
    try expect(calls == 1)
    try checkAccounting(broker)
    print(
        "PASS receipts · monotone retry keys, cancellation, uncertainty, quarantine, bounded history and reserved terminals"
    )
}

func capacityCases() throws {
    var broker = DelegationBroker(login: login)
    let lease = scope(targets: [x, y, window(13)])
    let a = try require(broker.enroll(identity: identity(&broker), scope: lease, expires: 100))
    _ = try admission(broker.offer(a, key: 1, intent: move([x]), targets: [x], revision: 1))
    _ = try admission(broker.offer(a, key: 2, intent: move([y]), targets: [y], revision: 1))
    try expect(
        broker.offer(a, key: 3, intent: move([window(13)]), targets: [window(13)], revision: 1) == .denied(.busy))
    try expect(broker.revoke(a))

    // Fill every quarantine slot without overlapping or retaining any active grant.
    // A distinct target must wait until one uncertain target is reconciled.
    var first: (LeaseChannel, UInt64)?
    for batch in 0..<4 {
        let start = UInt64(100 + 1024 * batch)
        let targets = Set((start..<(start + 1024)).map { window($0) })
        let batchScope = scope(targets: targets)
        let credential = identity(&broker)
        let channel = try require(broker.enroll(identity: credential, scope: batchScope, expires: 100))
        let id = try admission(broker.offer(channel, key: 1, intent: move(targets), targets: targets, revision: 1))
        if batch == 0 { first = (channel, id) }
        var issued = false
        try expect(
            broker.dispatch(
                channel, id: id, current: batchScope, revision: 1, touching: targets, performing: move(targets),
                observedAt: initialCut
            ) { issued = true })
        try expect(issued && broker.revoke(channel))
    }
    try expect(broker.quarantined == 4096)
    let fresh = try enroll(&broker)
    try expect(broker.offer(fresh, key: 1, intent: move([x]), targets: [x], revision: 1) == .denied(.busy))
    let (channel, held) = try require(first)
    try expect(
        broker.reconcile(
            channel, id: held, action: .layout, target: window(100),
            evidence: .layout(observedAt: freshCut, placement: afterMove)))
    let op = try admission(broker.offer(fresh, key: 1, intent: move([x]), targets: [x], revision: 1))
    try expect(broker.cancel(fresh, id: op))
    try expect(broker.quarantined == 4095)
    try checkAccounting(broker)
    print(
        "PASS limits · third disjoint target blocked, 4,096 unknown targets retained, reconciled capacity reusable"
    )
}
