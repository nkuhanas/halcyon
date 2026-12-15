// Deliberately fixed synthetic requests. A parent and a child share a private socketpair.
// FD 0 is duplex only in the child. stdout is reserved for statistics in both processes.
import Foundation

private let warm = 64
private let count = 2000

private func xfer<T>(_ fd: Int32, _ frame: inout T, _ send: Bool) {
    withUnsafeMutableBytes(of: &frame) { p in
        var offset = 0
        while offset < p.count {
            let start = p.baseAddress! + offset
            let n = send ? write(fd, start, p.count - offset) : read(fd, start, p.count - offset)
            if n < 0 && errno == EINTR { continue }
            if n <= 0 { exit(74) }
            offset += n
        }
    }
}

private struct Reply {
    var index: UInt64 = 0, digest: UInt64 = 0, epoch: UInt64 = 7, stale: UInt64 = 1
}
private func simulate(_ mode: String, _ tier: Int) {
    let s = Scale.tiers[tier]
    var a = mode == "A" ? Engine(s, false) : nil
    let ptr = mode == "A" ? nil : lab_v1_create(Int32(tier), mode == "C" ? 2 : 0)
    defer { if let ptr { lab_v1_destroy(ptr) } }
    var g = mode == "C" ? Graph(s) : nil
    var output = Array(repeating: Change(), count: s.windows)
    let entered = DispatchSemaphore(value: 0)
    let release = DispatchSemaphore(value: 0)
    let resumed = DispatchSemaphore(value: 0)
    DispatchQueue.global().async {
        entered.signal()
        guard release.wait(timeout: .now() + 10) == .success else { exit(75) }
        resumed.signal()
    }
    entered.wait()
    // A synthetic outage has already been declared. Turn requests are independent observations.
    var reply = Reply()
    output.withUnsafeMutableBufferPointer { out in
        for i in 0..<(warm + count) {
            if i == warm { bench_begin("dispatch", count) }
            var request: UInt64 = 0
            xfer(0, &request, false)
            let t = now_ns()
            guard request == i else { exit(76) }
            let v: UInt64
            if mode == "A" {
                let r = a!.apply(15, i, out)
                v = fold(r.0, out, r.1)
            } else if mode == "B" {
                let r = lab_v1_step(ptr!, 15, UInt32(i), out.baseAddress, out.count)
                precondition(r.written <= out.count)
                v = fold(r.digest, out, Int(r.written))
            } else {
                let j = g!.reduce(i)
                let status = g!.admit(i)
                let r = lab_v1_step(ptr!, 12, UInt32(i), out.baseAddress, out.count)
                precondition(r.written == 0)
                v = fold(mix(r.digest, status), out, g!.publish(j, out))
            }
            reply.index = request
            reply.digest = mix(reply.digest, v)
            if i >= warm { bench_sample(now_ns() - t) }
            xfer(0, &reply, true)
        }
    }
    bench_end(reply.digest, UInt64(count), 1, 0, 0)
    release.signal()
    guard resumed.wait(timeout: .now() + 2) == .success else { exit(77) }
    reply.stale = 0
    reply.epoch += 1
    xfer(0, &reply, true)
}
private func trial(_ mode: String, _ tier: Int) throws {
    var sockets = [Int32](repeating: -1, count: 2)
    guard socketpair(AF_UNIX, SOCK_STREAM, 0, &sockets) == 0 else { exit(78) }
    let fd = sockets[0]
    let p = Process()
    p.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
    p.arguments = [mode, String(tier), "fixture"]
    let input = FileHandle(fileDescriptor: sockets[1], closeOnDealloc: true)
    p.standardInput = input
    try p.run()
    try input.close()
    var r = Reply()
    for i in 0..<(warm + count) {
        var request = UInt64(i)
        if i == warm { bench_begin("staleReply", count) }
        let t = now_ns()
        xfer(fd, &request, true)
        xfer(fd, &r, false)
        if r.index != i || r.epoch != 7 || r.stale != 1 { exit(79) }
        if i >= warm { bench_sample(now_ns() - t) }
    }
    bench_end(r.digest, UInt64(count), 1, 0, 0)
    let final = r.digest
    xfer(fd, &r, false)
    close(fd)
    p.waitUntilExit()
    if p.terminationStatus != 0 || r.epoch != 8 || r.stale != 0 || final != r.digest { exit(80) }
}
@main struct Circuit {
    static func main() throws {
        let args = CommandLine.arguments
        if args.count == 3 {
            try trial(args[1], Int(args[2])!)
        } else if args.count == 4 && args[3] == "fixture" {
            simulate(args[1], Int(args[2])!)
        } else {
            exit(1)
        }
    }
}
