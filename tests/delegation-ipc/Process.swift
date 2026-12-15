import Darwin
import DesktopCore
import Foundation
import LocalSystem
import OfflineMetrics

// The owner launches this exact executable. A private inherited socketpair
// carries the bootstrap to each child. Credentials are never command arguments.
final class Child {
    private let process = Process()
    let control: Wire
    var pid: pid_t { process.processIdentifier }
    var running: Bool { process.isRunning }

    init(_ mode: String) throws {
        guard let binary = Bundle.main.executableURL else { throw Problem("missing executable") }
        let (owner, child) = try Socket.pair()
        control = Wire(owner)
        process.executableURL = binary
        process.arguments = [mode]
        process.standardInput = FileHandle(fileDescriptor: child.fd, closeOnDealloc: false)
        try process.run()
        child.closeNow()
    }

    @discardableResult
    func join() -> Bool {
        control.socket.closeNow()
        let deadline = monotonic() + 3 * sec
        while process.isRunning && monotonic() < deadline { usleep(1_000) }
        if process.isRunning {
            // Only this test-owned child is ever a termination target.
            _ = kill(pid, SIGKILL)
            process.waitUntilExit()
            return false
        }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    deinit { if process.isRunning { _ = join() } }
}

func inheritedControl() throws -> Wire {
    var address = sockaddr_un()
    var size = socklen_t(MemoryLayout.size(ofValue: address))
    let result = withUnsafeMutablePointer(to: &address) { ptr in
        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(STDIN_FILENO, $0, &size) }
    }
    guard result == 0, address.sun_family == AF_UNIX, getppid() > 1 else { throw Reason.unauthorized }
    // Check the owner parent before creating any ephemeral endpoint. macOS
    // socketpair peer credentials identify the creating process.
    try PeerIdentity().check(STDIN_FILENO, expectedParent: getppid())
    return Wire(try Socket(STDIN_FILENO))
}

struct Client {
    let control: Wire
    private var link: Wire?
    private var number: UInt64 = 0

    init(_ control: Wire) { self.control = control }

    private mutating func submit(_ request: AgentRequest) throws -> Wire {
        guard let link else { throw Reason.disconnected }
        number += 1
        try link.send(AgentFrame(number: number, sent: sampleTime(), request: request))
        return link
    }

    private mutating func invoke(_ job: ClientJob) throws -> ClientResult {
        let start = sampleTime()
        switch job {
        case .connect(let launch):
            link?.socket.closeNow()
            let directory = try Directory(isolated: launch.namespace)
            let socket = try directory.connect(until: monotonic() + timeout)
            try directory.identity.check(socket.fd, expectedParent: launch.brokerPID)
            let peer = Wire(socket)
            link = peer
            number = 0
            return .answer(try peer.receive(Answer.self), elapsed: sampleTime() - start)
        case .request(let request):
            let reply = try submit(request).receive(Answer.self)
            return .answer(reply, elapsed: sampleTime() - start)
        case .fragment:
            let wire = try submit(.projection)
            do {
                _ = try wire.receive(Answer.self)
                throw Problem("fragment completed beyond revoke")
            } catch Reason.disconnected {
                link = nil
                return .numbers(UInt64(wire.held))
            }
        case .replayRequest, .tornRequest:
            guard let link else { return .closed }
            let frame = AgentFrame(number: number + 1, sent: sampleTime(), request: .arrange)
            if case .tornRequest = job {
                try link.socket.sendAll(Data(try encode(frame).prefix(6)), until: monotonic() + timeout)
                shutdown(link.socket.fd, SHUT_WR)
            } else {
                try link.send(AgentFrame(number: number, sent: frame.sent, request: .arrange))
            }
            _ = try link.receive(Answer.self)
            throw Problem("malformed or repeated request accepted")
        case .stall:
            guard let link else { return .closed }
            var size: Int32 = 1024
            guard
                setsockopt(
                    link.socket.fd, SOL_SOCKET, SO_RCVBUF, &size,
                    socklen_t(MemoryLayout.size(ofValue: size))) == 0
            else { throw Reason.unavailable }
            var burst = Data()
            for _ in 0..<32 {
                number += 1
                burst.append(try encode(AgentFrame(number: number, sent: sampleTime(), request: .projection)))
            }
            try link.socket.sendAll(burst, until: monotonic() + timeout)
            return .numbers(0)
        case .drain:
            guard let link else { return .closed }
            // The kernel may already hold complete frames. Revocation must
            // discard pending requests and unsent data, not recall bytes.
            for _ in 0..<32 {
                guard case .rows = try link.receive(Answer.self) else { throw Problem("wrong queued data") }
            }
            throw Problem("all queued requests drained before revocation")
        case .runTraffic(let reader):
            // A separate process remains active while the owner drives
            // interactive work and another client refuses to read.
            try control.send(ClientResult.numbers(0))
            let expected = (1...readerRows(reader)).map { Row(window: UInt64(reader * 1000 + $0), revision: 1) }
            var times: [UInt64] = []
            var pollers = [watches(control.socket.fd)]
            while try waitFor(&pollers, until: monotonic()) == 0 {
                let start = sampleTime()
                guard case .rows(let rows, nil) = try submit(.projection).receive(Answer.self),
                    rows == expected, times.count < 65_536
                else { throw Problem("missing scoped projection under load") }
                times.append(sampleTime() - start)
            }
            guard case .stopTraffic = try control.receive(ClientJob.self) else {
                throw Problem("unexpected traffic command")
            }
            return .traffic(Distribution(times))
        case .sample: return .sample(TaskSample.read())
        case .stopTraffic, .quit, .die: throw Problem("unexpected client job")
        }
    }

    mutating func run() throws {
        while true {
            let job = try control.receive(ClientJob.self)
            switch job {
            case .quit: return
            case .die: _exit(0)
            default:
                do { try control.send(invoke(job)) } catch Reason.disconnected {
                    link = nil
                    try control.send(ClientResult.closed)
                }
            }
        }
    }
}
