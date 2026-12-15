import Darwin
import DesktopCore
import Dispatch
import Foundation
import LocalSystem
import Observer
import Synchronization

// Process-local test controls. None of these opcodes, fixture factories, or failure
// injectors are linked into the production command. The session, ACLs, watchdog,
// scheduling, codecs, sockets, reducer and read clients are production code.
struct Tier: Sendable {
    let windows, workspaces, displays, clients, rate: Int
    static let levels = [
        Tier(windows: 30, workspaces: 20, displays: 2, clients: 6, rate: 100),
        Tier(windows: 150, workspaces: 60, displays: 4, clients: 24, rate: 1_000),
        Tier(windows: 1_000, workspaces: 200, displays: 16, clients: 100, rate: 10_000),
    ]
    func sample(_ now: Tick, changed: Bool = false) -> Observation {
        let ds = (0..<displays).map { i in
            PanelSample(
                UInt32(i + 1), builtIn: i == 0, main: i == 0, x: i * 1280, y: 0, width: 1280, height: 800)
        }
        let rows = (0..<workspaces).map { i in
            let screen = i < 20 ? i / 10 : (i - 20) % displays
            let visible = i == 0 || i == 10 || (i >= 22 && i < 20 + displays)
            let space = i < 20 ? Space(slot(i + 1), .owner) : Space(SpaceID("agent.\(i)"), .allocated)
            return PlacementSample(space, display: UInt32(screen + 1), visible: visible)
        }
        let ws = (0..<windows).map { i in
            WindowSample(
                UInt64(i + 1), process: Int32(1 + i % 43), incarnation: 1,
                space: rows[(i + (changed ? 1 : 0)) % workspaces].space.id)
        }
        return Observation(
            version: .value("fixture", at: now), displays: .value(ds, at: now),
            placement: .value(rows, at: now), focus: .value(slot(changed ? 11 : 1), at: now),
            windows: .value(ws, at: now))
    }
}

private final class FeedPipe: Sendable {
    private let channels: Mutex<(Socket, Socket)>
    let fd: Int32
    init() throws {
        let pair = try Socket.pair()
        fd = pair.0.fd
        channels = Mutex(pair)
    }
    func notify(_ data: Data) throws {
        try channels.withLock { pair in
            guard try pair.1.send(data) == data.count else { throw Reason.outputLimit }
        }
    }
    func poll() throws -> Data {
        try channels.withLock { pair in try pair.0.read(upTo: 126) ?? Data() }
    }
}

private final class Injector: Sendable {
    private let destination = Mutex<FeedPipe?>(nil)
    func attach(_ port: FeedPipe?) { destination.withLock { $0 = port } }
    func route(_ bytes: Data) throws {
        if let active = destination.withLock({ $0 }) { try active.notify(bytes) }
    }

    func listen(_ control: SessionControl) {
        DispatchQueue(label: "qualification.fixture").async { [self] in
            defer { control.stop() }
            var buffer = [UInt8](repeating: 0, count: 128)
            while true {
                let n = Darwin.read(STDIN_FILENO, &buffer, buffer.count)
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { return }
                let bytes = Data(buffer.prefix(n))
                if bytes.contains(113) { return }  // q
                if bytes.contains(33) {
                    control.revokeConnections()
                    continue
                }  // !
                do { try route(bytes) } catch { return }
            }
        }
    }
}

private final class LabPort: ObservationPort {
    let input: FeedPipe
    let injector: Injector
    let tier: Tier
    var descriptor: Int32 { input.fd }
    private var stall = false, waiting = false, changed = false, interfere = false
    private var mode: UInt8 = 0
    init(_ injector: Injector, _ tier: Tier) throws {
        self.injector = injector
        self.tier = tier
        input = try FeedPipe()
        injector.attach(input)
    }
    func subscribe() throws { try input.notify(Data([1])) }
    func request() throws { try input.notify(Data([2])) }
    func stop() { injector.attach(nil) }

    func receive() throws -> [SourceEvent] {
        var result: [SourceEvent] = []
        for opcode in try input.poll() {
            switch opcode {
            case 1: result.append(.connected)
            case 2:
                guard !waiting else { throw Reason.protocolError }
                waiting = true
            case 46: result.append(.invalidated)  // .
            case 115: stall = true  // s
            case 117: stall = false  // u
            case 108: return [.lost(.disconnected)]  // l
            case 98: interfere = true  // b
            case 49, 57, 63: mode = opcode  // report one / report two / no inventory
            case 99, 112, 109: mode = opcode  // conflict / partial / malformed
            default: throw Reason.protocolError
            }
        }
        if waiting && !stall {
            changed.toggle()
            let t = monotonic()
            var sample = tier.sample(t, changed: changed)
            if mode == 49 || mode == 57 {
                let hint = WindowSample(9, process: 1, incarnation: 1, space: slot(9))
                sample.windows = .reported([hint], at: t, priorAge: 0, reason: .incompleteInventory)
                sample.publishedCounts = [slot(9): mode == 57 ? 2 : 1]
            }
            if mode == 63 { sample.windows = .incomplete(.incompleteInventory) }
            if mode == 99 { sample.focus = .conflict(.ambiguousFocus) }
            if mode == 112 { sample.windows = .incomplete(.unconfirmedWindow) }
            if mode == 109 { sample.placement = .failed(.malformed) }
            if interfere { result.append(.invalidated) }
            waiting = false
            interfere = false
            mode = 0
            result.append(.observation(sample, ReadCost()))
        }
        return result
    }
}

// Restrict synthetic IPC fixtures to an unpredictable, separate directory. Never claim
// the real observation lock, discover a vendor, modify login state or grant permissions.
func localLab(_ args: [String]) throws {
    guard args.count >= 3, let isolated = UUID(uuidString: args[1]) else { throw Reason.protocolError }
    let directory = try Directory(isolated: isolated)
    switch args[0] {
    case "host":
        guard let n = Int(args[2]), Tier.levels.indices.contains(n), try directory.claim() else {
            throw Reason.busy
        }
        let control = try SessionControl()
        let injector = Injector()
        injector.listen(control)
        let owner = ObservationSession(
            policy: try Profile.load(), control: control,
            makePort: { try LabPort(injector, Tier.levels[n]) })
        let health = try owner.run(in: directory) {
            try FileHandle.standardOutput.write(contentsOf: Data("{\"session\":\"ready\"}\n".utf8))
        }
        struct Summary: Encodable {
            let session = "stopped"
            let health: Health
        }
        var output = try Wire.encode(Summary(health: health))
        output.append(10)
        try FileHandle.standardOutput.write(contentsOf: output)
    case "read":
        let tail = Array(args.dropFirst(2))
        let request = try Request.parse(tail)
        var error = false
        try Client.run(request, via: directory) { reply in
            try reply.write(json: tail.contains("--json"))
            error = reply.error != nil
        }
        if error { exit(1) }
    case "tap", "burst", "churn", "reuse":
        try loadClient(args, via: directory)
    case "trickle", "malformed", "blocked":
        let client = try directory.connect(until: monotonic() + sec)
        defer { client.closeNow() }
        let bytes = try Wire.encode(Request.parse(Array(args.dropFirst(2))))
        let deadline = monotonic() + 3 * sec
        switch args[0] {
        case "blocked":
            var size: Int32 = 1024
            guard setsockopt(client.fd, SOL_SOCKET, SO_RCVBUF, &size, 4) == 0 else {
                throw Reason.unavailable
            }
            try client.sendAll(Frames.encode(bytes), until: deadline)
            sleep(4)
            return
        case "malformed":
            try client.sendAll(Frames.encode(Data(#"{"action":"write"}"#.utf8)), until: deadline)
        default: try client.sendAll(Frames.encode(bytes).prefix(3), until: deadline)
        }
        var pollers = [watches(client.fd)]
        guard try waitFor(&pollers, until: deadline) > 0 else { throw Reason.timeout }
        do {
            _ = try client.read()
            throw Reason.protocolError
        } catch Reason.disconnected {}
    default: throw Reason.unsupported
    }
}
// Instrumented builds can take longer to launch than a watchdog window. Keep the
// same native IPC and timers but exercise them from prewarmed client threads.
func sanitizedSession() throws {
    let token = UUID()
    let directory = try Directory(isolated: token)
    let login = directory.identity.login
    let path = "/private/tmp/halcyon.\(login.user).\(login.audit)." + token.uuidString.lowercased()
    guard try directory.claim() else { throw Reason.busy }
    defer { _ = rmdir(path) }
    let control = try SessionControl()
    let injector = Injector()
    let owner = ObservationSession(
        policy: try Profile.load(), control: control,
        makePort: { try LabPort(injector, Tier.levels[0]) })
    let errorText = Mutex("")
    let done = DispatchSemaphore(value: 0)
    let h = try owner.run(in: directory) {
        DispatchQueue.global().async {
            defer {
                control.stop()
                done.signal()
            }
            do {
                let local = try Directory(isolated: token)
                let session = Client(local)
                func wait(_ test: (Reply) -> Bool) throws -> Reply {
                    let end = monotonic() + 4 * sec
                    repeat {
                        let reply = try session.read(Request(.health))
                        if test(reply) { return reply }
                        usleep(20_000)
                    } while monotonic() < end
                    throw Reason.timeout
                }
                let seed = try wait { $0.quality == .verified }
                try injector.route(Data([115]))
                let joined = DispatchGroup()
                let valid = Mutex(0)
                for _ in 0..<5 {
                    joined.enter()
                    DispatchQueue.global().async {
                        defer { joined.leave() }
                        do {
                            var request = Request(.snapshot)
                            request.fresh = true
                            try Client.run(request, via: Directory(isolated: token)) { r in
                                if r.quality == .verified { valid.withLock { $0 += 1 } }
                            }
                        } catch { errorText.withLock { $0 = "fresh request \(error)" } }
                    }
                }
                _ = try wait { $0.health?.waitingReservations == 5 && $0.health?.slowReads == 1 }
                for _ in 0..<30 {
                    let r = try session.read(Request(.status))
                    try check(r.quality == .stale && r.fieldStates?.first?.reason == .providerSlow, "stalled")
                }
                try injector.route(Data([117]))
                try check(
                    joined.wait(timeout: .now() + 2) == .success && valid.withLock({ $0 }) == 5,
                    "shared completion")
                try injector.route(Data([108]))
                _ = try wait { $0.epoch != seed.epoch && $0.quality == .verified }
                control.revokeConnections()
                // Revoke the entire connection set. No transparent reconnect on this lease.
                usleep(50_000)
                try rejected("revoked lease was reused") { _ = try session.read(Request(.snapshot)) }
                let replacement = Client(local)
                let ok = try replacement.read(Request(.health))
                try check(ok.health?.revocations == 1, "replacement lease")
                let (a, b) = try Socket.pair()
                let principal = try withExtendedLifetime(b) { try local.identity.check(a.fd) }
                control.revoke(principal)
                usleep(50_000)
                try rejected("revoked principal") {
                    try Client.run(Request(.status), via: local) { _ in }
                }
            } catch { errorText.withLock { $0 = String(describing: error) } }
        }
    }
    guard done.wait(timeout: .now() + 1) == .success else { throw Reason.timeout }
    let failure = errorText.withLock { $0 }
    try check(failure.isEmpty, failure)
    try check(h.sourceGaps == 1 && h.revocations == 1 && h.rejectedPeers >= 1, "missing loss/revocation")
    try balanced(h.operations)
    print(
        "PASS · prewarmed authenticated channels, 5 shared requests, 30 stale replies, reconnect and revocation"
    )
}
