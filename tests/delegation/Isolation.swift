import Delegation
import DesktopCore

func isolationCases() throws {
    var broker = DelegationBroker(login: login)
    let bad = identity(&broker)
    let mixed = scope(targets: [x, window(12, birth: 8)])
    try expect(broker.enroll(identity: bad, scope: mixed, expires: 100) == nil)
    let a = try enroll(&broker)
    let conflicting = identity(&broker, 1)
    try expect(
        broker.enroll(
            identity: conflicting, scope: scope(1, targets: [window(13, birth: 7)]),
            expires: 100) == nil)
    let b = try enroll(&broker, 1)
    let one = try admission(broker.offer(a, key: 1, intent: move([x]), targets: [x], revision: 1))
    try expect(broker.cancel(a, id: one))
    for key in 1...DelegationBroker.historyLimit {
        let id = try admission(
            broker.offer(b, key: UInt64(key), intent: move([window(13)]), targets: [window(13)], revision: 1))
        try expect(broker.cancel(b, id: id))
    }
    try expect(!broker.receipts.contains { $0.id == one }, "audit already rotated")
    try expect(broker.lookup(a, id: one)?.status == .cancelled && broker.lookup(b, id: one) == nil)
    try expect(broker.offer(a, key: 1, intent: move([x]), targets: [x], revision: 1) == .duplicate(one))
    try expect(broker.lookup(b, id: b.generation << 32 | 1) == nil, "own retry window exceeded")

    let plan = try admission(broker.offer(a, key: 2, intent: move([x]), targets: [x], revision: 100))
    try expect(
        broker.dispatch(
            a, id: plan, current: scope(), revision: 100, touching: [x], performing: move([x]),
            observedAt: initialCut
        ) {})
    try expect(broker.markUnknown(a, id: plan))
    try expect(
        broker.reconcile(
            a, id: plan, action: .layout, target: x, evidence: .layout(observedAt: freshCut, placement: afterMove))
    )
    let edit = try admission(broker.offer(a, key: 3, intent: .editModel(.increment), targets: [x], revision: 1))
    try expect(
        broker.dispatch(
            a, id: edit, current: scope(), revision: 1, touching: [x], performing: .editModel(.increment),
            observedAt: initialCut
        ) {})
    try expect(broker.markUnknown(a, id: edit))
    var other = DelegationBroker(login: login)
    let alias = try enroll(&other)
    try expect(
        !broker.reconcile(
            alias, id: edit, action: .editModel, target: x, evidence: .model(observedAt: freshCut, revision: 2)))
    try expect(
        !broker.reconcile(
            a, id: plan, action: .layout, target: x, evidence: .layout(observedAt: freshCut, placement: afterMove))
    )
    try expect(
        !broker.reconcile(
            a, id: edit, action: .layout, target: x, evidence: .layout(observedAt: freshCut, placement: afterMove))
    )
    try expect(
        !broker.reconcile(
            a, id: plan, action: .editModel, target: x, evidence: .model(observedAt: freshCut, revision: 101)))
    try expect(broker.quarantined == 1)
    try expect(
        broker.reconcile(
            a, id: edit, action: .editModel, target: x, evidence: .model(observedAt: freshCut, revision: 2)))
    try expect(broker.quarantined == 0 && broker.lookup(a, id: edit)?.status == .effectUnknown)
    try checkAccounting(broker)
    print("PASS isolation · PID lifetimes, independent receipt retention and operation-specific recovery")
}
