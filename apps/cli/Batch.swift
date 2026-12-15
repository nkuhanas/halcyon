import Darwin
import DesktopCore
import Foundation
import LocalSystem
import Observer

// Explicit bounded reuse for a local reader. The input is a series of JSON arrays
// of CLI arguments. No evaluating strings, command forwarding or nested subscriptions.
enum Batch {
    static func run(via directory: Directory) throws -> Bool {
        let client = Client(directory)
        let stop = monotonic() + Client.lifetime
        var idle = monotonic() + Client.idle
        var pollers = [watches(STDIN_FILENO)]
        var buffer = Data()
        var bytes = [UInt8](repeating: 0, count: 2048)
        var count = 0
        while true {
            if let end = buffer.firstIndex(of: 10) {
                guard count < Client.rounds else { throw Reason.resourceLimit }
                guard monotonic() < stop else { throw Reason.timeout }
                let line = buffer[..<end]
                guard line.count <= Wire.requestLimit,
                    let args = try? JSONDecoder().decode([String].self, from: line),
                    !args.contains("--json")
                else { throw Reason.protocolError }
                let request = try Request.parse(args)
                guard request.action != .watch else { throw Reason.unsupported }
                let reply = try client.read(request)
                try reply.write(json: true)
                if reply.error != nil { return false }
                count += 1
                buffer.removeSubrange(...end)
                idle = monotonic() + Client.idle
                continue
            }
            guard buffer.count <= Wire.requestLimit else { throw Reason.outputLimit }
            guard try waitFor(&pollers, until: min(stop, idle)) > 0 else { throw Reason.timeout }
            let n = Darwin.read(STDIN_FILENO, &bytes, bytes.count)
            if n < 0 && errno == EINTR { continue }
            guard n >= 0 else { throw Reason.disconnected }
            if n == 0 {
                guard buffer.isEmpty else { throw Reason.protocolError }
                return true
            }
            buffer.append(contentsOf: bytes.prefix(n))
        }
    }
}
