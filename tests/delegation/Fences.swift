import Delegation
import DesktopCore

func authorityCases() throws {
    var broker = DelegationBroker(login: login)
    var another = DelegationBroker(login: login)
    let credential = identity(&broker)
    try expect(another.enroll(identity: credential, scope: scope(), expires: 100) == nil)
    try expect(broker.enroll(identity: credential, scope: scope(), expires: 0) == nil)
    for invalid in [
        scope(display: 0), scope(allocation: 0), scope(workspace: ""), scope(workspace: "owner.9"),
        scope(workspace: "internal.park"), scope(generation: 0), scope(targets: []),
        scope(targets: [window(0)]), scope(targets: [x, window(11, birth: 7)]),
        scope(targets: [window(11, birth: 0)]),
    ] {
        try expect(broker.enroll(identity: credential, scope: invalid, expires: 100) == nil)
    }
    let globals = LeaseAction.allCases.filter { !LeaseAction.background.contains($0) }
    for action in globals {
        try expect(
            broker.enroll(identity: credential, scope: scope(), expires: 100, allowed: [action]) == nil)
    }
    let a = try require(broker.enroll(identity: credential, scope: scope(), expires: 100))
    try expect(broker.enroll(identity: credential, scope: scope(1), expires: 100) == nil)
    try expect(!another.active(a) && !another.revoke(a))
    for duplicate in [
        scope(1, display: 2), scope(1, allocation: 8), scope(1, workspace: "Q"),
        scope(1, targets: [x]), scope(1, targets: [window(11, birth: 7)]),
    ] {
        let b = identity(&broker, 1)
        try expect(broker.enroll(identity: b, scope: duplicate, expires: 100) == nil)
    }
    let conflicts = [
        identity(&broker, 1, agent: "A"), identity(&broker, 1, session: "U"),
    ]
    for b in conflicts { try expect(broker.enroll(identity: b, scope: scope(1), expires: 100) == nil) }
    let b = try enroll(&broker, 1, rights: [.read])
    for action in globals {
        try expect(
            broker.offer(a, key: 1, intent: .request(action), targets: [x], revision: 1) == .denied(.attention))
    }
    for absent: Set<LeaseWindow> in [[], [owner], [x, owner], [window(11, birth: 7)], [window(14)]] {
        try expect(broker.offer(a, key: 1, intent: move(absent), targets: absent, revision: 1) == .denied(.denied))
    }
    try expect(
        broker.offer(b, key: 1, intent: move(scope(1).windows), targets: scope(1).windows, revision: 1)
            == .denied(.denied))
    try expect(!broker.updateWidget(b, text: "forbidden"))
    try expect(broker.subscribe(b) == nil)
    let op = try admission(broker.offer(a, key: 1, intent: move([x]), targets: [x], revision: 1))
    var touched = false
    try expect(
        !broker.dispatch(
            b, id: op, current: scope(), revision: 1, touching: [x], performing: move([x]), observedAt: initialCut
        ) {
            touched = true
        })
    try expect(
        !broker.dispatch(
            a, id: op, current: scope(), revision: 1, touching: [x, y], performing: move([x, y]),
            observedAt: initialCut
        ) {
            touched = true
        })
    try expect(!touched && broker.receipts.first?.reason == .wrongTarget)
    let wrong = try admission(broker.offer(a, key: 2, intent: move([y]), targets: [y], revision: 1))
    try expect(
        !broker.dispatch(
            a, id: wrong, current: scope(), revision: 2, touching: [y], performing: move([y]),
            observedAt: initialCut
        ) {
            touched = true
        })
    try expect(!touched && broker.receipts.last?.reason == .staleRevision)
    let misrouted = try admission(broker.offer(a, key: 3, intent: move([x]), targets: [x], revision: 1))
    try expect(
        !broker.dispatch(
            a, id: misrouted, current: scope(), revision: 1, touching: [x], performing: .request(.type),
            observedAt: initialCut
        ) {
            touched = true
        })
    try expect(!touched && broker.receipts.last?.reason == .denied)
    try expect(broker.revoke(a))
    try expect(!broker.revoke(a))
    try expect(broker.enroll(identity: credential, scope: scope(), expires: 100) == nil)
    let fresh = try enroll(&another)
    let current = try admission(another.offer(fresh, key: 1, intent: move([x]), targets: [x], revision: 1))
    try expect(current == op && fresh.generation == a.generation)
    try expect(
        !another.dispatch(
            a, id: current, current: scope(), revision: 1, touching: [x], performing: move([x]),
            observedAt: initialCut
        ) {
            touched = true
        })
    try expect(!touched && another.lookup(a, id: current) == nil)
    try expect(another.cancel(fresh, id: current))
    try expect(!another.cancel(fresh, id: current))
    try checkAccounting(another)
    try checkAccounting(broker)
    print(
        "PASS authority · issuer, registration, scope conflicts, global permissions, complete effects and restart"
    )
}

func dispatchCases() throws {
    // Revoke on either side of issue, cause a helper failure, drop a channel,
    // expire at equality, and simulate wake before any deferred callback.
    for barrier in [
        LeaseDenial.revoked, .expired, .disconnected, .displayLost, .helperLost, .suspended, .cancelled,
    ] {
        for issued in [false, true] {
            var broker = DelegationBroker(login: login)
            let a = try enroll(&broker)
            let op = try admission(broker.offer(a, key: 1, intent: move([x]), targets: [x], revision: 1))
            broker.advance(to: 99)
            var calls = 0
            if issued {
                try expect(
                    broker.dispatch(
                        a, id: op, current: scope(), revision: 1, touching: [x], performing: move([x]),
                        observedAt: initialCut
                    ) { calls += 1 })
            }
            switch barrier {
            case .expired:
                try expect(broker.active(a))
                try expect(broker.advance(to: 100))
                try expect(!broker.revoke(a))
                try expect(!broker.advance(to: 99) && !broker.active(a))
            case .suspended: broker.suspend()
            case .cancelled:
                try expect(broker.cancel(a, id: op))
                try expect(!broker.cancel(a, id: op))
            default: try expect(broker.revoke(a, reason: barrier))
            }
            try expect(
                !broker.dispatch(
                    a, id: op, current: scope(), revision: 1, touching: [x], performing: move([x]),
                    observedAt: initialCut
                ) { calls += 1 })
            try expect(!broker.verify(a, id: op, current: scope(), observedRevision: 2))
            let receipt = try require(broker.receipts.first)
            try expect(receipt.status == (issued ? .effectUnknown : .cancelled) && receipt.reason == barrier)
            try expect(broker.quarantined == (issued ? 1 : 0) && calls == (issued ? 1 : 0))
            try checkAccounting(broker)
        }
    }
    for stale in [
        scope(display: 3), scope(generation: 6), scope(workspace: "Q2"), scope(allocation: 9),
        scope(targets: [x, window(12, birth: 7)]), scope(targets: [window(13), y]),
        scope(targets: [LeaseWindow(id: x.id, birth: x.birth, pid: 2), y]),
    ] {
        var broker = DelegationBroker(login: login)
        let channel = try enroll(&broker)
        var sends = 0
        let one = try admission(
            broker.offer(channel, key: 1, intent: .editModel(.increment), targets: [x], revision: 1))
        let two = try admission(broker.offer(channel, key: 2, intent: move([y]), targets: [y], revision: 1))
        try expect(
            broker.dispatch(
                channel, id: one, current: scope(), revision: 1, touching: [x], performing: .editModel(.increment),
                observedAt: initialCut
            ) { sends += 1 })
        try expect(
            !broker.dispatch(
                channel, id: two, current: stale, revision: 1, touching: [y], performing: move([y]),
                observedAt: initialCut
            ) { sends += 1 })
        try expect(sends == 1 && !broker.active(channel))
        try expect(broker.receipts.map(\.status) == [.effectUnknown, .cancelled])
        try checkAccounting(broker)
    }
    var broker = DelegationBroker(login: login)
    let channel = try enroll(&broker)
    let first = try admission(
        broker.offer(channel, key: 1, intent: move([x]), targets: [x], revision: 1, deadline: 3))
    var calls = 0
    try expect(
        broker.dispatch(
            channel, id: first, current: scope(), revision: 1, touching: [x], performing: move([x]),
            observedAt: initialCut
        ) { calls += 1 })
    try expect(!broker.verify(channel, id: first, current: scope(), observedRevision: 1))
    let second = try admission(
        broker.offer(channel, key: 2, intent: move([y]), targets: [y], revision: 1, deadline: 3))
    broker.advance(to: 3)
    try expect(
        !broker.dispatch(
            channel, id: second, current: scope(), revision: 1, touching: [y], performing: move([y]),
            observedAt: initialCut
        ) { calls += 1 })
    try expect(broker.receipts.map(\.reason) == [.timedOut, .timedOut])
    try expect(broker.active(channel))
    let third = try admission(broker.offer(channel, key: 3, intent: move([y]), targets: [y], revision: 1))
    try expect(
        !broker.dispatch(
            channel, id: third, current: scope(), revision: 1, touching: [y], performing: move([y]),
            observedAt: initialCut,
            available: false
        ) {
            calls += 1
        })
    try expect(broker.receipts.last?.reason == .unavailable)
    let fourth = try admission(broker.offer(channel, key: 4, intent: move([y]), targets: [y], revision: 1))
    try expect(
        !broker.dispatch(
            channel, id: fourth, current: scope(), revision: 1, touching: [y], performing: move([y]),
            observedAt: initialCut,
            permitted: false
        ) {
            calls += 1
        })
    try expect(!broker.active(channel) && calls == 1 && broker.receipts.last?.reason == .policyChanged)
    try checkAccounting(broker)
    print(
        "PASS dispatch · 14 issue barriers, expiry at equality, identity turnover, deadlines, missing provider and rights"
    )
}
