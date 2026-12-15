import Darwin
import DesktopCore
import Foundation
import LocalSystem

package enum Client {
    // Keep the same signed client and wire path for CLI and qualification. Delivery is
    // synchronous with this caller only. A blocked consumer applies socket backpressure.
    package static func run(
        _ request: Request, via directory: Directory,
        receive: (Reply) throws -> Void
    ) throws {
        try request.validate()
        let start = monotonic()
        let connectionDeadline = start + 1_000 * ms
        let data = try Wire.encode(request)
        guard data.count <= Wire.requestLimit else { throw Reason.outputLimit }
        let outbound = Frames.encode(data)
        let socket = try directory.connect(until: connectionDeadline)
        defer { socket.closeNow() }
        try socket.sendAll(outbound, until: connectionDeadline)
        let deadline =
            request.action == .watch
            ? start + Tick((request.seconds ?? 30) + 3) * sec
            : start + (request.fresh ? 2_250 : 1_250) * ms
        var frames = Frames(limit: Wire.responseLimit + 1)
        var pollers = [watches(socket.fd)]
        var session: SessionID?
        var last: UInt64?
        var resync = false
        while monotonic() < deadline {
            guard try waitFor(&pollers, until: deadline) > 0 else { throw Reason.timeout }
            guard let part = try socket.read() else { continue }
            try frames.append(part)
            while let bytes = try frames.pop() {
                let arrival = monotonic()
                guard var reply = try? JSONDecoder().decode(Reply.self, from: bytes),
                    reply.schema == 1, reply.id == request.id, reply.action == request.action
                else {
                    throw Reason.protocolError
                }
                reply.clientNs = arrival - start
                if reply.error != nil {
                    try receive(reply)
                    return
                }
                guard let source = reply.session, session == nil || session == source else {
                    throw Reason.protocolError
                }
                session = source
                if request.action == .watch {
                    guard let event = reply.event else { throw Reason.protocolError }
                    switch event {
                    case .gap:
                        guard !resync, reply.cursor == nil else { throw Reason.protocolError }
                        resync = true
                    case .seed, .change:
                        guard let rev = reply.revision, reply.cursor == "\(source.rawValue)/\(rev)",
                            !resync || event == .seed, last.map({ rev > $0 }) ?? true,
                            event != .change || last.map({ $0 + 1 == rev }) ?? true
                        else {
                            throw Reason.protocolError
                        }
                        if event == .change && last == nil {
                            guard rev > 0, request.after == "\(source.rawValue)/\(rev - 1)" else {
                                throw Reason.protocolError
                            }
                        }
                        resync = false
                        last = rev
                    case .end:
                        guard !resync else { throw Reason.protocolError }
                    }
                } else if reply.event != nil {
                    throw Reason.protocolError
                }
                Trace.point(
                    "ClientReceipt", connection: reply.connection ?? 0,
                    ticket: reply.admission ?? 0, revision: reply.revision ?? 0)
                try receive(reply)
                if request.action != .watch || reply.event == .end { return }
            }
        }
        throw Reason.timeout
    }
}
