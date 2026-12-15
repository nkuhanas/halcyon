import Darwin
import DesktopCore
import Foundation
import LocalSystem
import OfflineMetrics

final class Agent {
    let child: Child
    var connection: UUID?
    var pid: pid_t { child.pid }

    init() throws { child = try Child("--agent-child") }

    func start(_ job: ClientJob) throws { try child.control.send(job) }
    func result() throws -> ClientResult { try child.control.receive(ClientResult.self) }

    func run(_ job: ClientJob) throws -> ClientResult {
        try start(job)
        return try result()
    }

    func connect(_ launch: AgentLaunch) throws {
        guard case .answer(.connected(let id), _) = try run(.connect(launch)) else {
            throw Problem("connection failed")
        }
        connection = id
    }

    func request(_ request: AgentRequest) throws -> Answer {
        guard case .answer(let answer, _) = try run(.request(request)) else { throw Problem("closed channel") }
        return answer
    }

    func request(_ request: AgentRequest, expecting expected: Answer) throws {
        try expect(try self.request(request) == expected, "incorrect agent reply")
    }

    func sample() throws -> TaskSample {
        guard case .sample(let result) = try run(.sample) else { throw Problem("agent counters missing") }
        return result
    }
}

final class Owner {
    let launch: AgentLaunch
    private let broker: Child
    private let link: Wire
    private var children: [Agent] = []
    private var cleaned = false

    init() throws {
        let boot = Boot(namespace: UUID(), secret: UUID())
        let broker = try Child("--broker-child")
        self.broker = broker
        launch = AgentLaunch(namespace: boot.namespace, brokerPID: broker.pid)
        do {
            try expect(try broker.control.call(boot, Bool.self), "bootstrap failure")
            let directory = try Directory(isolated: boot.namespace)
            let endpoint = try directory.connect(until: monotonic() + timeout)
            try directory.identity.check(endpoint.fd, expectedParent: broker.pid)
            link = Wire(endpoint)
            try expect(try link.call(boot.secret, Bool.self), "owner authentication failure")
        } catch {
            _ = broker.join()
            _ = try? Self.removeNamespace(boot.namespace)
            throw error
        }
    }

    func child() throws -> Agent {
        let client = try Agent()
        children.append(client)
        try client.connect(launch)
        return client
    }

    func send(_ request: OwnerRequest) throws -> OwnerReply {
        try link.call(OwnerFrame(sent: sampleTime(), request: request), OwnerReply.self)
    }

    func command(_ request: OwnerRequest) throws {
        guard case .ok = try send(request) else { throw Problem("owner request denied") }
    }

    func audit() throws -> Audit {
        guard case .status(let state) = try send(.status) else { throw Problem("missing owner projection") }
        return state
    }

    func until(_ file: StaticString = #fileID, _ line: UInt = #line, _ condition: (Audit) -> Bool) throws -> Audit
    {
        let stop = monotonic() + 3 * sec
        repeat {
            let result = try audit()
            if condition(result) { return result }
            usleep(1_000)
        } while monotonic() < stop
        throw Problem("observation timeout", file, line)
    }

    func prepare(_ client: Agent, _ seat: Seat) throws -> Permit {
        guard let connection = client.connection,
            case .binding(let binding) = try send(
                .prepare(connection: connection, expectedPID: client.pid, seat: seat))
        else { throw Problem("owner preparation failed") }
        try expect(
            binding.connection == connection && binding.grant > 0 && binding.expires > 0,
            "missing connection binding")
        switch seat {
        case .primary:
            try expect(
                binding.login == "offline.L3" && binding.project == "J" && binding.task == "T"
                    && binding.principal == "A" && binding.session == "U.\(binding.attempt)"
                    && binding.epoch == 1 && binding.allocation == binding.attempt + 4
                    && binding.workspaceGeneration == 5 && binding.workspace == "agent.Q"
                    && binding.windows.map(\.generation) == [11, 12, 13]
                    && binding.windows.allSatisfy { $0.birth == 6 && $0.pid == 100 + $0.generation },
                "incorrect primary scope")
        case .reader(let index):
            try expect(
                binding.principal == "B\(index)" && binding.workspace == "agent.reader.\(index)"
                    && binding.windows.count == readerRows(index), "reader scope")
        }
        let permit = Permit(binding: binding, nonce: UUID())
        try command(.install(permit))
        return permit
    }

    @discardableResult
    func enroll(_ client: Agent, _ seat: Seat) throws -> Permit {
        let permit = try prepare(client, seat)
        try client.request(.redeem(permit), expecting: .accepted)
        return permit
    }

    func samples() throws -> [TaskSample] {
        guard case .sample(let host) = try send(.sample) else { throw Problem("broker counters missing") }
        return try [TaskSample.read(), host] + children.map { try $0.sample() }
    }

    private static func removeNamespace(_ id: UUID) throws {
        let directory = try Directory(isolated: id)
        guard try directory.claim() else { throw Problem("retained broker lock") }
        try directory.clearStale()
        let user = directory.identity.login
        let path = "/private/tmp/halcyon.\(user.user).\(user.audit)." + id.uuidString.lowercased()
        try expect(rmdir(path) == 0, "test directory cleanup failed")
    }

    func crash() throws {
        try link.send(OwnerFrame(sent: sampleTime(), request: .crash))
        do {
            _ = try link.receive(OwnerReply.self)
            throw Problem("crashed process responded")
        } catch Reason.disconnected {}
        try expect(broker.join(), "broker not reaped")
    }

    // The parent owns all subprocesses, including after a lost broker.
    // Closing control prevents fresh work. Join checks kernel process exit.
    func finish() throws {
        guard !cleaned else { return }
        for child in children where child.child.running { try? child.start(.quit) }
        let joined = children.map { $0.child.join() }
        try? link.send(OwnerFrame(sent: sampleTime(), request: .shutdown))
        link.socket.closeNow()
        let stopped = broker.join()
        try Self.removeNamespace(launch.namespace)
        cleaned = true
        try expect(stopped && joined.allSatisfy { $0 }, "child cleanup failure")
    }

    deinit { try? finish() }
}
