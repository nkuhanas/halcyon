import Darwin
import DesktopCore
import Foundation

package let readable = Int16(POLLIN)
package let writable = Int16(POLLOUT)
package let ended = Int16(POLLHUP | POLLERR | POLLNVAL)
package func watches(_ fd: Int32, _ events: Int16 = readable) -> pollfd {
    pollfd(fd: fd, events: events, revents: 0)
}
@discardableResult package func waitFor(_ descriptors: inout [pollfd], until: Tick?) throws -> Int32 {
    while true {
        let now = monotonic()
        let delay: Int32 = until.map { $0 <= now ? 0 : Int32(clamping: ($0 - now - 1) / ms + 1) } ?? -1
        let n = poll(&descriptors, nfds_t(descriptors.count), delay)
        if n >= 0 { return n }
        if errno != EINTR { throw Reason.disconnected }
    }
}

package final class Socket {
    package private(set) var fd: Int32
    package init(_ owned: Int32) throws {
        fd = owned
        guard fd >= 0 else { throw Reason.resourceLimit }
        var one: Int32 = 1
        guard fcntl(fd, F_SETFD, FD_CLOEXEC) == 0,
            fcntl(fd, F_SETFL, O_NONBLOCK) == 0,
            setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout.size(ofValue: one))) == 0
        else {
            closeNow()
            throw Reason.unavailable
        }
    }
    package func closeNow() {
        if fd >= 0 {
            _ = Darwin.close(fd)
            fd = -1
        }
    }
    deinit { closeNow() }
    package static func pair() throws -> (Socket, Socket) {
        var fds = [Int32](repeating: -1, count: 2)
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0 else { throw Reason.resourceLimit }
        let left: Socket
        do { left = try Socket(fds[0]) } catch {
            Darwin.close(fds[1])
            throw error
        }
        return (left, try Socket(fds[1]))
    }

    // nil means would block. EOF and errors never return an empty payload.
    package func read(upTo limit: Int = 16_384) throws -> Data? {
        guard limit > 0 else { throw Reason.outputLimit }
        var chunk = Data(count: limit)
        let count = chunk.withUnsafeMutableBytes { Darwin.recv(fd, $0.baseAddress, limit, 0) }
        if count < 0 && (errno == EAGAIN || errno == EINTR) { return nil }
        guard count > 0 else { throw Reason.disconnected }
        chunk.count = count
        return chunk
    }
    package func send(_ data: Data, from start: Int = 0) throws -> Int {
        guard start < data.count else { return 0 }
        let n = data.withUnsafeBytes {
            Darwin.send(fd, $0.baseAddress!.advanced(by: start), data.count - start, 0)
        }
        if n < 0 && (errno == EAGAIN || errno == EINTR) { return 0 }
        if n <= 0 { throw Reason.disconnected }
        return n
    }
    package func sendAll(_ data: Data, until deadline: Tick) throws {
        var offset = 0
        while offset < data.count {
            guard monotonic() < deadline else { throw Reason.timeout }
            let n = try send(data, from: offset)
            if n == 0 {
                var items = [watches(fd, writable)]
                guard try waitFor(&items, until: deadline) > 0 else { throw Reason.timeout }
            }
            offset += n
        }
    }
}

package struct Frames {
    private var bytes = Data()
    package let limit: Int
    package init(limit: Int) { self.limit = limit }
    package var held: Int { bytes.count }
    package static func encode(_ payload: Data, kind: UInt8 = 1) -> Data {
        var count = UInt32(payload.count + 1).bigEndian
        var out = withUnsafeBytes(of: &count) { Data($0) }
        out.append(kind)
        out.append(payload)
        return out
    }
    package mutating func append(_ part: Data) throws {
        guard part.count <= limit + 4 + 16384 - bytes.count else { throw Reason.outputLimit }
        bytes.append(part)
    }
    package mutating func pop(kind: UInt8 = 1) throws -> Data? {
        guard bytes.count >= 4 else { return nil }
        let size = bytes.prefix(4).reduce(0) { $0 * 256 + Int($1) }
        guard size >= 2, size <= limit else { throw Reason.protocolError }
        guard bytes.count >= size + 4 else { return nil }
        let f = bytes.dropFirst(4).prefix(size)
        guard f.first == kind else { throw Reason.protocolError }
        let result = Data(f.dropFirst())
        bytes = Data(bytes.dropFirst(size + 4))
        return result
    }
}
