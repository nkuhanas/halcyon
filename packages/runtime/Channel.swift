import Darwin
import DesktopCore
import Foundation
import LocalSystem

// One canonical request at a time. There is room for one response or one
// subscription frame, including while a partially written frame is in flight.
final class Channel {
    let id: UInt64
    let socket: Socket
    let opened: Tick
    var arrived: Tick
    var leased = false
    var rounds = 0
    var principal: PrincipalID?
    var authenticated: Tick?
    var input = Frames(limit: Wire.requestLimit + 1)
    var request: Request?
    var ticket: Admission.Ticket?
    var dispatched: Tick?
    var stream: Stream?
    var waitingFor: UInt64?
    var deadline: Tick
    var output = Data()
    var offset = 0
    var terminal = false
    private var tuned = false

    init(_ id: UInt64, _ socket: Socket, at now: Tick) {
        self.id = id
        self.socket = socket
        opened = now
        arrived = now
        deadline = now + sec
    }
    func reset(at now: Tick) {
        arrived = 0
        ticket = nil
        dispatched = nil
        request = nil
        waitingFor = nil
        terminal = false
        output = Data()
        offset = 0
        deadline = min(opened + Client.lifetime, now + Client.idle)
    }
    // Even while a different principal has the turn, preserve the original receipt timestamp.
    func notice(at now: Tick) {
        if arrived == 0 {
            arrived = now
            deadline = min(deadline, now + sec)
        }
    }
    func ingest() throws -> Request? {
        guard request == nil else {
            if try socket.read(upTo: 1) != nil { throw Reason.protocolError }
            return nil
        }
        guard let bytes = try socket.read(upTo: Wire.requestLimit + 6 - input.held) else { return nil }
        try input.append(bytes)
        guard let payload = try input.pop() else { return nil }
        guard input.held == 0 else { throw Reason.protocolError }
        let r = try Wire.request(payload)
        guard rounds == 0 || (leased && r.reuse == true) else { throw Reason.protocolError }
        rounds += 1
        request = r
        return r
    }
    func due(_ feed: Feed, at now: Tick) -> Bool {
        guard output.isEmpty else { return false }
        if let waitingFor { return feed.completions >= waitingFor }
        return stream?.due(feed.desk.revision, at: now) == true
    }
    func flush() throws -> Bool {
        offset += try socket.send(output, from: offset)
        return offset == output.count
    }
    func pack(_ reply: Reply, view: Data?, final: Bool, at now: Tick) throws {
        guard output.isEmpty else { throw Reason.protocolError }
        var data = try Trace.stage("Encode") { try Wire.encode(reply) }
        if let view, reply.error == nil {
            data.append(10)
            data.append(view)
        }
        let limit = stream == nil ? Wire.responseLimit : Stream.frameLimit - 5
        terminal = final
        if data.count > limit {
            guard let request else { throw Reason.protocolError }
            data = try Wire.encode(Reply(request, origin: reply.origin, error: .outputLimit))
            terminal = true
        }
        // On Darwin the default local stream may admit only 8 KiB. Let a single
        // authenticated snapshot use up to 64 KiB, without enlarging any watch
        // or unauthenticated channel. Refusal simply keeps the partial-write path.
        if !tuned && request?.action == .snapshot && data.count > 8192 {
            tuned = true
            var bytes: Int32 = 65_536
            _ = setsockopt(socket.fd, SOL_SOCKET, SO_SNDBUF, &bytes, socklen_t(MemoryLayout<Int32>.size))
        }
        output = Frames.encode(data)
        offset = 0
        deadline = now + sec
    }
}
