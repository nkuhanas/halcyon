import Darwin
import DesktopCore
import Foundation
import LocalSystem
import OfflineMetrics

// Only this qualification executable has an endpoint. Owner and agent controls
// are distinct types. App and observation data cannot enter the agent protocol.
enum Seat: Codable, Equatable {
    case primary
    case reader(Int)
}

struct Binding: Equatable, Codable {
    struct Window: Equatable, Codable {
        let generation, pid, birth: UInt64
    }

    let broker, connection: UUID
    let login: String
    let principal, project, task, session: String
    let attempt, grant, expires, allocation, attachment, epoch, workspaceGeneration: UInt64
    let workspace: String
    let windows: [Window]
}

// Only the owner can install this nonce on the trusted control channel.
// The credentials never appear in argv, filenames, environment or reports.
struct Permit: Equatable, Codable {
    let binding: Binding
    let nonce: UUID
}

struct AgentLaunch: Codable {
    let namespace: UUID
    let brokerPID: pid_t
}

struct Boot: Codable {
    let namespace, secret: UUID
}

enum AgentAction: String, Codable {
    case focus, activate, type, pointer, clipboard, capture
}

enum AgentRequest: Codable {
    case redeem(Permit)
    case projection, subscribe
    case replay(UUID)
    case widget(String)
    case arrange, increment, queueResize
    case cancel(UUID)
    case lookup(UUID)
    case global(AgentAction)
}

struct AgentFrame: Codable {
    let number, sent: UInt64
    let request: AgentRequest
}

struct Row: Equatable, Codable {
    let window, revision: UInt64
}

enum Answer: Codable, Equatable {
    case accepted, denied, gap
    case connected(UUID)
    case rows([Row], cursor: UUID?)
    case changes([[Row]], resume: UUID)
    case receipt(UUID, status: String)
}

// Parent instructions on inherited private socketpairs, never on the broker's
// client endpoint. These intentionally include adversarial client behavior.
enum ClientJob: Codable {
    case connect(AgentLaunch)
    case request(AgentRequest)
    case fragment, stall, drain, runTraffic(reader: Int), stopTraffic, replayRequest, tornRequest
    case sample, quit, die
}

enum ClientResult: Codable {
    case answer(Answer, elapsed: UInt64)
    case sample(TaskSample)
    case numbers(UInt64)
    case traffic(Distribution)
    case closed
}

struct OwnerFrame: Codable {
    let sent: UInt64
    let request: OwnerRequest
}

enum OwnerRequest: Codable {
    case prepare(connection: UUID, expectedPID: pid_t, seat: Seat)
    case install(Permit)
    case status, step, input, revoke
    case disconnect(UUID)
    case recover, secondary, lateCallback
    case suppressModelReadback
    case holdOutput(UUID)
    case sample, resetMetrics, report, disableCache
    case shutdown, crash
}

enum OwnerReply: Codable {
    case ok, denied
    case binding(Binding)
    case status(Audit)
    case sample(TaskSample)
    case report(Summary)
}

// The owner sees only fixture ordinals for the primary receiver and bounded
// accounting. This type is never serialized to a delegated channel.
struct Audit: Codable {
    let tick, delivered, primaryInputs: Int
    let slot: Int
    let selected: UInt64?
    let geometry: [Int]
    let active, widget, complete: Bool
    let confirmedWrites: UInt64
    let receipts: [String]
    let unresolved, reservations, quarantine: Int
    let connections, heldFrames, blockedWriters: Int
    let droppedSuffixes, lateSends: Int
}

struct Problem: Error, CustomStringConvertible {
    let description: String
    init(_ message: String, _ file: StaticString = #fileID, _ line: UInt = #line) {
        description = "\(file):\(line) \(message)"
    }
}

func expect(
    _ condition: @autoclosure () throws -> Bool, _ message: String,
    _ file: StaticString = #fileID, _ line: UInt = #line
) throws {
    if try !condition() { throw Problem(message, file, line) }
}

let timeout: Tick = 15 * sec
let frameLimit = 65_536

func encode<T: Encodable>(_ value: T) throws -> Data {
    let payload = try JSONEncoder().encode(value)
    guard payload.count < frameLimit else { throw Problem("frame limit") }
    return Frames.encode(payload)
}

// Blocking waits are confined to test drivers and bootstrap. Broker traffic
// uses nonblocking socket I/O on a bounded fair event loop.
final class Wire {
    let socket: Socket
    private var frames = Frames(limit: frameLimit)
    var held: Int { frames.held }

    init(_ socket: Socket) { self.socket = socket }

    func send<T: Encodable>(_ value: T) throws {
        try socket.sendAll(encode(value), until: monotonic() + timeout)
    }

    func receive<T: Decodable>(_ type: T.Type) throws -> T {
        let stop = monotonic() + timeout
        while monotonic() < stop {
            if let frame = try frames.pop() { return try JSONDecoder().decode(type, from: frame) }
            var wait = [watches(socket.fd)]
            guard try waitFor(&wait, until: stop) > 0 else { break }
            if let data = try socket.read() { try frames.append(data) }
        }
        throw Reason.timeout
    }

    func call<T: Encodable, U: Decodable>(_ query: T, _ type: U.Type) throws -> U {
        try send(query)
        return try receive(type)
    }
}

// The non-reading peer has a maximum-size scope to saturate its socket.
func readerRows(_ index: Int) -> Int { index == 12 ? 1024 : 192 }
