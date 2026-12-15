import Delegation
import DesktopCore

// R1-review/delegation.md's worked schedule. Issue and readback are distinct
// events so the test can inspect the effect before certifying its receipt.
func runTrace(verbose: Bool) throws {
    var broker = DelegationBroker(login: login, startingGeneration: 7)
    var control = Owner()
    var world = World()
    let channel = try enroll(&broker)
    let lease = scope()
    try expect(channel.generation == 7 && channel.expires == 100)
    try expect(broker.publish(channel, current: lease, models: world.models))
    let seed = try require(broker.subscribe(channel))
    try expect(seed.projection.rows.map(\.target) == [x, y] && seed.cursor.sequence == 0)
    try expect(broker.updateWidget(channel, text: "Q · processing"))
    let writing = try require(broker.beginEncoding(channel))
    try expect(broker.finishEncoding(channel, ticket: writing))
    try expect(broker.send(channel, ticket: writing, limit: 1)?.count == 1)
    let encoding = try require(broker.beginEncoding(channel))
    var layout: UInt64 = 0
    var pending: UInt64 = 0
    var queued: UInt64 = 0
    var foreground: AttentionTicket?
    var later: [LeaseChannel] = []

    for tick in Tick(1)...120 {
        try expect(broker.advance(to: tick))
        if tick == 26 {
            try expect(broker.revoke(channel))
            try expect(!broker.active(channel) && broker.widget(channel) == nil)
            try expect(broker.queuedBytes == 0 && broker.pendingFrames == 0)
            try expect(broker.receipts.map(\.status) == [.verified, .effectUnknown, .cancelled])
            try expect(broker.receipts.map(\.finishedAt) == [6, 26, 26])
            try expect(broker.receipts.map(\.reason) == [nil, .revoked, .revoked])
            try expect(broker.quarantined == 1)
            try checkAccounting(broker)
        }

        control.input(tick)
        broker.ownerIntent()
        world.primary.input(tick)

        switch tick {
        case 5:
            layout = try admission(
                broker.offer(channel, key: 1, intent: move([x]), targets: [x], revision: world.revision))
            try expect(
                broker.dispatch(
                    channel, id: layout, current: lease, revision: world.revision, touching: [x],
                    performing: move([x]), observedAt: initialCut
                ) {
                    world.issue(.layout)
                })
            try expect(broker.receipts.map(\.status) == [.issued])
        case 6:
            try expect(world.frame == [0, 0, 400, 500] && world.revision == 2)
            try expect(broker.verify(channel, id: layout, current: lease, observedRevision: world.revision))
            try expect(broker.lookup(channel, id: layout)?.status == .verified)
            try expect(broker.receipts.first?.delivered == true)
        case 7:
            foreground = broker.attentionTicket()
        case 8:
            let old = try require(foreground)
            try expect(!broker.issueAttention(old) { world.issue(.focus) })
        case 12:
            try expect(
                broker.offer(channel, key: 2, intent: .request(.type), targets: [x], revision: world.revision)
                    == .denied(.attention))
            try expect(broker.reservations == 0 && broker.receipts.count == 1)
        case 15:
            pending = try admission(
                broker.offer(
                    channel, key: 3, intent: .editModel(.increment), targets: [x], revision: world.revision))
            try expect(
                broker.dispatch(
                    channel, id: pending, current: lease, revision: world.revision, touching: [x],
                    performing: .editModel(.increment), observedAt: initialCut
                ) {
                    world.issue(.editModel)
                })
            // Intentionally withhold the acknowledgement and this target's readback.
            try expect(broker.receipts.last?.status == .issued)
        case 22:
            queued = try admission(
                broker.offer(channel, key: 4, intent: move([y]), targets: [y], revision: world.revision))
        case 25:
            try expect(broker.receipts.map(\.status) == [.verified, .issued, .queued])
            try expect(broker.receipts.map(\.issuedAt) == [5, 15, nil])
            try expect(broker.widget(channel) != nil && broker.queuedBytes > 0 && broker.pendingFrames == 2)
            try checkAccounting(broker, unresolved: 2)
        case 27:
            try expect(
                !broker.dispatch(
                    channel, id: queued, current: lease, revision: world.revision, touching: [y],
                    performing: move([y]), observedAt: initialCut
                ) {
                    world.issue(.layout, y)
                })
            try expect(!broker.finishEncoding(channel, ticket: encoding))
            try expect(broker.send(channel, ticket: writing, limit: 64) == nil)
            try expect(broker.lookup(channel, id: pending) == nil && broker.projection(channel) == nil)
            try expect(!broker.acknowledge(channel, id: pending))
            // Even a callback claiming fresh readback after the revoke cannot
            // rewrite a terminal outcome. The late acknowledgement proves less.
            try expect(!broker.verify(channel, id: pending, current: lease, observedRevision: world.revision))
            try expect(broker.receipts.map(\.status) == [.verified, .effectUnknown, .cancelled])
        case 30:
            try expect(
                broker.offer(channel, key: 5, intent: move([y]), targets: [y], revision: world.revision)
                    == .denied(.denied))
        case 32:
            let identityA9 = identity(&broker, 2, attempt: 5, agent: "A")
            let a9 = try require(broker.enroll(identity: identityA9, scope: scope(2), expires: 100))
            try expect(a9.generation == 9)
            later = [a9, try enroll(&broker, 1)]
            for (other, index) in zip(later, [UInt64(2), 1]) {
                let own = scope(index)
                var records = world.models
                for target in own.windows { records[target] = 0 }
                try expect(broker.publish(other, current: own, models: records))
                let fresh = try require(broker.subscribe(other))
                try expect(fresh.cursor.sequence == 0)
                try expect(Set(fresh.projection.rows.map(\.target)) == own.windows)
                guard case .denied = broker.replay(other, after: seed.cursor),
                    case .denied = broker.replay(other, after: fresh.cursor, claiming: 2)
                else { throw Failure("cursor leak") }
                try expect(broker.lookup(other, id: pending) == nil && broker.lookup(other, id: .max) == nil)
                try expect(!broker.finishEncoding(other, ticket: encoding))
                try expect(broker.send(other, ticket: writing, limit: 128) == nil)
                try expect(!broker.cancel(other, id: queued))
            }
        case 61:
            try expect(
                !broker.reconcile(
                    channel, id: pending, action: .editModel, target: x,
                    evidence: .model(observedAt: freshCut, revision: 2)))
            try expect(world.models[x] == world.revision)
            try expect(
                broker.reconcile(
                    channel, id: pending, action: .editModel, target: x,
                    evidence: .model(observedAt: freshCut, revision: world.revision)))
            try expect(broker.receipts[1].status == .effectUnknown)
            for next in later { try expect(broker.revoke(next)) }
        default: break
        }
        try expect(
            world.primary == control && world.primary.delivered.count == Int(tick), "owner drift at \(tick)")
        if verbose {
            let statuses = broker.receipts.map { $0.status.rawValue }.joined(separator: ",")
            print(
                "tick=\(tick) owner=\(control.delivered.count) grant=\(broker.active(channel)) receipts=\(statuses) buffered=\(broker.queuedBytes) quarantined=\(broker.quarantined)"
            )
        }
    }
    let totals = broker.totals
    try expect(totals.offered == 5 && totals.admitted == 3 && totals.denied == 2 && totals.issued == 2)
    try expect(totals.verified == 1 && totals.unknown == 1 && totals.cancelled == 1)
    try expect(world.issues == [.layout, .editModel] && world.captureCount == 0)
    try expect(world.primary.delivered == Array(1...120))
    try expect(broker.activeCount == 0 && broker.pendingFrames == 0 && broker.quarantined == 0)
    try checkAccounting(broker)
    print(
        "PASS A7 · 120/120 owner ticks · 5 offered, 2 denied, 3 admitted, 2 issued, 1 verified, 1 unknown, 1 cancelled, 0 unresolved · no stale sends"
    )
}

// Same owner cadence with no revocation. Every authorized background turn
// verifies from the model, then the grant expires at equality.
func successControl() throws {
    var broker = DelegationBroker(login: login)
    let channel = try enroll(&broker)
    let lease = scope()
    var control = Owner()
    var world = World()
    for tick in Tick(1)...120 {
        broker.advance(to: tick)
        broker.ownerIntent()
        control.input(tick)
        world.primary.input(tick)
        if tick < 100 {
            let op = try admission(
                broker.offer(
                    channel, key: tick, intent: .editModel(.increment), targets: [x], revision: world.revision))
            try expect(
                broker.dispatch(
                    channel, id: op, current: lease, revision: world.revision, touching: [x],
                    performing: .editModel(.increment), observedAt: initialCut
                ) { world.issue(.editModel) })
            try expect(broker.acknowledge(channel, id: op))
            try expect(broker.lookup(channel, id: op)?.status == .issued)
            try expect(world.models[x] == tick + 1)
            try expect(broker.verify(channel, id: op, current: lease, observedRevision: world.revision))
            try expect(broker.lookup(channel, id: op)?.status == .verified)
            try expect(broker.updateWidget(channel, text: "Verified \(tick)"))
        } else {
            try expect(!broker.active(channel) && broker.widget(channel) == nil)
        }
        try expect(world.primary == control)
    }
    try expect(broker.totals.verified == 99 && world.issues.count == 99)
    try expect(broker.activeCount == 0 && broker.quarantined == 0)
    try checkAccounting(broker)
    print("PASS success · 99 verified background writes, 120 owner ticks, grant expired at 100")
}
