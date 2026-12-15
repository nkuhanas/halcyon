// Link against only the reviewed revision. These are assertions of old defects.
import Delegation
import DesktopCore
import OfflineDesktop
import PlatformSimulator
import WindowPlanner

@main
enum ReviewedDesktop {
    static func main() throws {
        var session = DesktopSession()
        session.send(.run(.allocate))
        let (channel, scope) = try session.requireLease()
        var broker = session.broker
        let seed = session.state
        var machine = try DesktopMachine(seed: seed)
        let space = SpaceID("agent.Q")
        let first = seed.trees[space]!.leaves.first!
        let forty = try machine.prepare(.resize(first, space, .init(2, 5)), tick: 0)
        let sixty = try machine.prepare(.resize(first, space, .init(3, 5)), tick: 0)
        let targets = try forty.touched(in: scope)
        let alternative = try sixty.touched(in: scope)
        let rev = seed.version.revision
        precondition(targets == alternative && forty.plan.next != sixty.plan.next)
        guard case .admitted(let id) = broker.offer(
            channel, key: 1, action: .layout, targets: targets, revision: rev)
        else { fatalError() }
        let retry = broker.offer(channel, key: 1, action: .layout, targets: alternative, revision: rev)
        let ran = broker.dispatch(channel, id: id, current: scope, revision: rev, touching: alternative,
                                  performing: .layout) {
            _ = try? machine.submit(sixty)
        }
        let verified = broker.verify(channel, id: id, current: scope, observedRevision: machine.state.version.revision)
        precondition(ran && verified && machine.state == sixty.plan.next)
        print("40/60 admitted. Same key 60/40 \(retry). Substitution verified. Writes \(machine.platform.writeCount)")

        broker = session.broker
        machine = try DesktopMachine(seed: seed)
        guard case .admitted(let held) = broker.offer(
            channel, key: 1, action: .layout, targets: targets, revision: rev)
        else { fatalError() }
        precondition(broker.dispatch(channel, id: held, current: scope, revision: rev, touching: targets,
                                     performing: .layout) {
            _ = try? machine.submit(forty, fault: .partial(1))
        })
        broker.markUnknown(channel, id: held)
        try machine.recover()
        precondition(machine.platform.readback == machine.platform.snapshot.confirmed && machine.state == seed)
        let cleared = targets.filter {
            broker.reconcile(channel, id: held, action: .layout, target: $0, observedRevision: machine.state.version.revision)
        }.count
        let next = broker.offer(channel, key: 2, action: .layout, targets: targets, revision: rev)
        precondition(broker.quarantined == 3 && cleared == 0 && broker.reservations == 0)
        print("Partial compensated. Reservations 0. Held \(broker.quarantined). Next edit \(next)")

        var timeline = DesktopSession(scenario: .workflow)
        for _ in 0..<26 { timeline.send(.next) }
        let editor = timeline.scene.displays.flatMap(\.windows).first { $0.app == .editor }!
        precondition(timeline.scene.ownerTicks == 26 && editor.inputs == 4)
        print("Turn \(timeline.tick). Footer \(timeline.scene.ownerTicks). Editor \(editor.inputs)")
        var idle = DesktopSession()
        let attention = idle.broker.attentionTicket()
        idle.send(.next)
        var elapsed = idle.broker
        precondition(!elapsed.issueAttention(attention) {})
        print("Idle turn. Counted \(idle.scene.ownerTicks). Attention invalidated")
    }
}
