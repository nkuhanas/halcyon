import BarChild
import Darwin
import Foundation

// The only control transport is a pair of inherited descriptors, never a
// listener. Small bounded JSON records travel up, single bytes travel down.
package enum Instruction: UInt8, Sendable {
    case present = 80, quit = 81
}

package struct Signal: Codable, Sendable {
    package enum Kind: String, Codable, Sendable { case ready, painted, leave, failed }
    package let kind: Kind
    package let health: Health
    package init(_ kind: Kind, _ health: Health = Health()) {
        self.kind = kind
        self.health = health
    }
}

package enum Channel {
    package static func pair() throws -> (Int32, Int32) {
        var pair = [Int32](repeating: -1, count: 2)
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0 else { throw SessionError.transport }
        guard pair.allSatisfy({ $0 > STDERR_FILENO && fcntl($0, F_SETFD, FD_CLOEXEC) == 0 }) else {
            for fd in pair { close(fd) }
            throw SessionError.transport
        }
        return (pair[0], pair[1])
    }
    package static func send(_ value: Data, to fd: Int32) throws {
        guard value.count <= 4096, !value.isEmpty,
              value.withUnsafeBytes({ Darwin.send(fd, $0.baseAddress!, value.count, MSG_DONTWAIT) }) == value.count
        else { throw SessionError.transport }
    }
    package static func report(_ signal: Signal) throws {
        var data = try JSONEncoder().encode(signal)
        data.append(10)
        try send(data, to: STDOUT_FILENO)
    }
    package static func available(_ fd: Int32, milliseconds: Int32) throws -> Bool {
        var item = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        let result = poll(&item, 1, milliseconds)
        if result < 0 && errno == EINTR { return false }
        guard result >= 0 else { throw SessionError.transport }
        return result > 0
    }

    struct Reader {
        private var pending = Data()
        mutating func receive(_ fd: Int32) throws -> [Signal] {
            var bytes = [UInt8](repeating: 0, count: 4096)
            let n = Darwin.recv(fd, &bytes, bytes.count, MSG_DONTWAIT)
            if n < 0 && (errno == EINTR || errno == EAGAIN) { return [] }
            guard n > 0 else { throw SessionError.transport }
            pending.append(contentsOf: bytes.prefix(n))
            var events: [Signal] = []
            while let end = pending.firstIndex(of: 10) {
                let frame = pending[..<end]
                guard events.count < 16, frame.count < 4096,
                      let item = try? JSONDecoder().decode(Signal.self, from: frame)
                else { throw SessionError.transport }
                pending.removeSubrange(...end)
                events.append(item)
            }
            guard pending.count < 4096 else { throw SessionError.transport }
            return events
        }
    }
}

package enum Usage {
    package static func sample() -> (cpu: UInt64, footprint: UInt64, rss: UInt64, idleWakeups: UInt64,
                                     interrupts: UInt64, childCPU: UInt64) {
        var info = rusage_info_v4()
        let rc = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0)
            }
        }
        var scale = mach_timebase_info_data_t()
        guard rc == 0, mach_timebase_info(&scale) == KERN_SUCCESS, scale.denom != 0 else { return (0, 0, 0, 0, 0, 0) }
        func micros(_ ticks: UInt64) -> UInt64 {
            UInt64(Double(ticks) * Double(scale.numer) / Double(scale.denom) / 1_000)
        }
        return (micros(info.ri_user_time + info.ri_system_time), info.ri_phys_footprint,
                info.ri_resident_size, info.ri_pkg_idle_wkups, info.ri_interrupt_wkups,
                micros(info.ri_child_user_time + info.ri_child_system_time))
    }
}
