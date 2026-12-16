import BarChild
import BarSession
import Darwin
import Foundation

enum Clock {
    static let ms: UInt64 = 1_000_000
    static let second: UInt64 = 1_000_000_000
    static var now: UInt64 { BarChild.now }
    static func wait(_ deadline: UInt64, atMost: Int32 = 1_000) -> Int32 {
        let current = now
        return current >= deadline ? 0 : Int32(min(UInt64(atMost), (deadline - current + ms - 1) / ms))
    }
}

struct Lifetime: Hashable, Sendable {
    let pid: pid_t
    let birth: UInt64

    init(_ pid: pid_t) throws {
        var b = proc_bsdinfo()
        let size = Int32(MemoryLayout.size(ofValue: b))
        guard pid > 1, proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &b, size) == size, b.pbi_pid == UInt32(pid),
              b.pbi_uid == getuid(), b.pbi_start_tvsec > 0,
              b.pbi_start_tvsec < UInt64.max / 1_000_000, b.pbi_start_tvusec < 1_000_000
        else { throw TrialError.process }
        self.pid = pid
        birth = b.pbi_start_tvsec * 1_000_000 + b.pbi_start_tvusec
    }

    var current: Bool { (try? Lifetime(pid)) == self }

    func executable() throws -> String {
        var bytes = [CChar](repeating: 0, count: 4096)
        let n = proc_pidpath(pid, &bytes, UInt32(bytes.count))
        guard n > 0, n < bytes.count, current else { throw TrialError.process }
        return String(decoding: bytes.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}

// A PID can only be signalled by the process that spawned it, and only
// while that child is unreaped. A peer-supplied number is never a signal target.
package final class TrialChild {
    package let pid: pid_t
    package let fd: Int32
    private var status: Int32?
    private var closed = false
    private var pending = Data()

    package init(_ path: String, _ args: [String], subscription: Bool = false) throws {
        let (host, peer) = try Channel.pair()
        defer { close(peer) }
        do {
            pid = try BarChild.launch(path, args, input: subscription ? nil : peer, output: peer)
            fd = host
        } catch {
            close(host)
            throw error
        }
    }
    deinit { stop() }

    package func send(_ data: Data) throws {
        guard !closed else { throw TrialError.channel }
        try Channel.send(data, to: fd)
    }

    package func line(until deadline: UInt64) throws -> Data {
        while !closed {
            if let end = pending.firstIndex(of: 10) {
                let line = Data(pending[..<end])
                pending.removeSubrange(...end)
                guard !line.isEmpty, line.count <= 4095 else { throw TrialError.channel }
                return line
            }
            let wait = Clock.wait(deadline)
            guard wait > 0, pending.count < 4096 else { throw TrialError.timeout }
            if try !Channel.available(fd, milliseconds: wait) { continue }
            var page = [UInt8](repeating: 0, count: 4096)
            let n = recv(fd, &page, page.count, MSG_DONTWAIT)
            if n < 0 && (errno == EINTR || errno == EAGAIN) { continue }
            guard n > 0 else { throw TrialError.channel }
            pending.append(contentsOf: page.prefix(n))
        }
        throw TrialError.channel
    }

    func waiting(_ ms: Int32 = 0) throws -> Bool {
        if pending.contains(10) { return true }
        return try Channel.available(fd, milliseconds: ms)
    }
    var quiet: Bool { !closed && pending.isEmpty && (try? waiting()) == false }

    package func pollExit() -> Int32? {
        if let status { return status }
        var code: Int32 = 0
        var result: pid_t
        repeat { result = waitpid(pid, &code, WNOHANG) } while result < 0 && errno == EINTR
        if result == pid { status = code }
        if result < 0 { status = -1 }
        return status
    }

    private(set) var killedForCleanup = false

    @discardableResult
    package func stop(graceMS: UInt64 = 0) -> Int32 {
        if !closed { close(fd); closed = true }
        let end = Clock.now + graceMS * Clock.ms
        while pollExit() == nil && Clock.now < end { usleep(2_000) }
        if let status { return status }
        killedForCleanup = kill(pid, SIGKILL) == 0
        var code: Int32 = 0
        while waitpid(pid, &code, 0) < 0 && errno == EINTR {}
        status = code
        return code
    }
}
