import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif
#if os(Linux)
import CLinux
#endif

// Where macOS and Linux differ below Foundation. Everything else in the operations code is shared.

package enum Platform {
    #if os(Linux)
    package static func peer(_ fd: Int32) -> pid_t? {
        var peer = linux_peer()
        var size = socklen_t(MemoryLayout<linux_peer>.size)
        return getsockopt(fd, SOL_SOCKET, SO_PEERCRED, &peer, &size) == 0 ? peer.pid : nil
    }
    #endif

    package static func streamSocket() -> Int32 {
        #if os(Linux)
        socket(AF_UNIX, Int32(SOCK_STREAM.rawValue), 0)
        #else
        socket(AF_UNIX, SOCK_STREAM, 0)
        #endif
    }

    /// A write to a closed socket or pipe fails instead of ending this process.
    package static func surviveClosed(_ fd: Int32, pipe: Bool = false) {
        #if os(Linux)
        signal(SIGPIPE, SIG_IGN)
        #else
        if pipe {
            _ = fcntl(fd, F_SETNOSIGPIPE, 1)
        } else {
            var on: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        }
        #endif
    }

    package static func sha256(_ data: Data) -> String {
        #if canImport(CryptoKit)
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        #else
        digest(data)
        #endif
    }

    /// SHA-256 (FIPS 180-4), so the Linux build needs no package. It fingerprints evidence and random keys, never passwords.
    package static func digest(_ data: Data) -> String {
        // The first 32 bits of the fractional parts of the roots of the first primes.
        let primes = (2...311).filter { n in !(2..<n).contains { $0 * $0 <= n && n % $0 == 0 } }
        func fraction(_ root: (UInt64) -> UInt64, _ prime: Int) -> UInt32 { UInt32(truncatingIfNeeded: root(UInt64(prime))) }
        let k = primes.map { fraction(cubeRoot, $0) }
        var h = primes.prefix(8).map { fraction(squareRoot, $0) }
        var message = [UInt8](data)
        let bits = UInt64(message.count) * 8
        message.append(0x80)
        while message.count % 64 != 56 { message.append(0) }
        message += (0..<8).map { UInt8(truncatingIfNeeded: bits >> (56 - 8 * UInt64($0))) }
        func rotate(_ x: UInt32, _ n: UInt32) -> UInt32 { x >> n | x << (32 - n) }
        var w = [UInt32](repeating: 0, count: 64)
        for start in stride(from: 0, to: message.count, by: 64) {
            for i in 0..<16 { w[i] = (0..<4).reduce(0) { $0 << 8 | UInt32(message[start + 4 * i + $1]) } }
            for i in 16..<64 {
                let a = w[i - 15], b = w[i - 2]
                w[i] = w[i - 16] &+ (rotate(a, 7) ^ rotate(a, 18) ^ a >> 3) &+ w[i - 7] &+ (rotate(b, 17) ^ rotate(b, 19) ^ b >> 10)
            }
            var v = h
            for i in 0..<64 {
                let mix = rotate(v[4], 6) ^ rotate(v[4], 11) ^ rotate(v[4], 25)
                let first = v[7] &+ mix &+ (v[4] & v[5] ^ ~v[4] & v[6]) &+ k[i] &+ w[i]
                let second = (rotate(v[0], 2) ^ rotate(v[0], 13) ^ rotate(v[0], 22)) &+ (v[0] & v[1] ^ v[0] & v[2] ^ v[1] & v[2])
                v = [first &+ second, v[0], v[1], v[2], v[3] &+ first, v[4], v[5], v[6]]
            }
            for i in 0..<8 { h[i] = h[i] &+ v[i] }
        }
        return h.map { String(format: "%08x", $0) }.joined()
    }

    /// floor(sqrt(n) · 2³²) and floor(cbrt(n) · 2³²), by bisection in exact integers.
    private static func squareRoot(_ n: UInt64) -> UInt64 { root(n) { x, limit in x.multipliedFullWidth(by: x) <= (limit, 0) } }
    private static func cubeRoot(_ n: UInt64) -> UInt64 {
        root(n) { x, limit in
            // x³ ≤ n · 2⁹⁶, with x below 2³⁵: compare the top words of x² · x.
            let square = x.multipliedFullWidth(by: x)
            let low = square.low.multipliedFullWidth(by: x), high = square.high * x
            let (top, carry) = high.addingReportingOverflow(low.high)
            return !carry && (top, low.low) <= (limit << 32, 0)
        }
    }
    private static func root(_ n: UInt64, _ fits: (UInt64, UInt64) -> Bool) -> UInt64 {
        var low: UInt64 = 0, high: UInt64 = 1 << 37
        while high - low > 1 {
            let middle = (low + high) / 2
            if fits(middle, n) { low = middle } else { high = middle }
        }
        return low
    }
}
