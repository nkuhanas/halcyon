import Foundation
import Operations
import Synchronization
#if os(Linux)
import CLinux
@preconcurrency import Dispatch
#endif

/// Runs a program on a terminal of its own and carries bytes both ways, so that a pasted image can be answered here.
/// Everything else passes unread. The Mac's side watches for Ctrl+V, because another machine cannot see its clipboard.
/// The other machine's side watches for the image that the Mac's side sends among the keys.
package final class Relay: Sendable {
    /// Ctrl+V as a terminal sends it: plain, or with either form of extended keys.
    package static let pasteKeys = ["\u{16}", "\u{1B}[118;5u", "\u{1B}[27;5;118~"].map { Data($0.utf8) }

    /// Gets what to type instead of one Ctrl+V, or nil to pass the key on.
    package typealias Answer = @Sendable (Data?) -> Void
    package enum Side: Sendable {
        case mac(@Sendable (_ key: Data, _ done: @escaping Answer) -> Void)
        case other(@Sendable (_ image: Data, _ done: @escaping Answer) -> Void)
    }

    private enum Event { case resized, ended(Int32), pasted(Int, Data?) }
    private static let original = Mutex<(fd: Int32, state: termios)?>(nil)

    private let events = Mutex<[Event]>([])
    private let wake: (read: Int32, write: Int32)
    private let master, slave, input, output: Int32
    private let limit: Double

    /// Returns at once. `ended` gets the exit status after the last output is written, on another thread.
    package static func start(_ arguments: [String], input: Int32 = 0, output: Int32 = 1, limit: Double = 20,
                              side: Side, ended: @escaping @Sendable (Int32) -> Void) throws {
        let relay = try Relay(input, output, limit)
        let pid: pid_t
        do { pid = try relay.spawn(arguments) } catch { relay.finish(); throw error }
        var state = termios()
        if tcgetattr(input, &state) == 0 {
            original.withLock { $0 = (input, state) }
            cfmakeraw(&state)
            tcsetattr(input, TCSADRAIN, &state)
        }
        let resize = DispatchSource.makeSignalSource(signal: SIGWINCH, queue: .global())
        resize.setEventHandler { relay.post(.resized) }
        resize.resume()
        Thread.detachNewThread { relay.post(.ended(Platform.wait(pid))) }
        Thread.detachNewThread {
            let status = relay.loop(side)
            resize.cancel()
            restore()
            relay.finish()
            ended(status)
        }
    }

    /// Gives the terminal its own settings back. Also for a signal that ends this process.
    package static func restore() {
        original.withLock { saved in
            guard var state = saved?.state, let fd = saved?.fd else { return }
            tcsetattr(fd, TCSADRAIN, &state)
            saved = nil
        }
    }

    private init(_ input: Int32, _ output: Int32, _ limit: Double) throws {
        (self.input, self.output, self.limit) = (input, output, limit)
        var pair: [Int32] = [-1, -1]
        master = posix_openpt(O_RDWR | O_NOCTTY)
        guard master >= 0, grantpt(master) == 0, unlockpt(master) == 0, let name = ptsname(master) else {
            throw PlatformError(description: "cannot make a terminal: \(String(cString: strerror(errno)))")
        }
        // Held open until the end, so no output is lost when the program closes its side.
        slave = open(name, O_RDWR | O_NOCTTY)
        guard slave >= 0, pipe(&pair) == 0 else {
            throw PlatformError(description: "cannot open a terminal: \(String(cString: strerror(errno)))")
        }
        wake = (pair[0], pair[1])
        for fd in [master, pair[0], pair[1]] { _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK) }
        var state = termios()
        if tcgetattr(input, &state) == 0 { tcsetattr(slave, TCSANOW, &state) }
        resize()
    }

    private func spawn(_ arguments: [String]) throws -> pid_t {
        guard let name = ptsname(master) else { throw PlatformError(description: "the terminal has no name") }
        var actions = Platform.spawnActions(), attributes = Platform.spawnAttributes(Platform.newSession)
        defer { posix_spawn_file_actions_destroy(&actions); posix_spawnattr_destroy(&attributes) }
        // The first terminal a new session opens becomes its own, so passphrase prompts and Ctrl+C work.
        posix_spawn_file_actions_addopen(&actions, 0, name, O_RDWR, 0)
        posix_spawn_file_actions_adddup2(&actions, 0, 1)
        posix_spawn_file_actions_adddup2(&actions, 0, 2)
        var env = ProcessInfo.processInfo.environment
        env["TMUX"] = nil
        return try Platform.spawn("/usr/bin/env", arguments, env: env, actions: &actions, attributes: &attributes)
    }

    private func finish() { for fd in [master, slave, wake.read, wake.write] { close(fd) } }

    private func resize() {
        var size = winsize()
        if ioctl(output, UInt(TIOCGWINSZ), &size) == 0 { _ = ioctl(master, UInt(TIOCSWINSZ), &size) }
    }

    private func post(_ event: Event) {
        events.withLock { queue in
            queue.append(event)
            // Under the lock, which `loop` takes before the descriptors close.
            if !finished.load(ordering: .relaxed) { _ = write(wake.write, "!", 1) }
        }
    }
    private let finished = Atomic(false)

    private func loop(_ side: Side) -> Int32 {
        var typed = Data(), waiting = Data(), reader = Paste.Reader(), held: (key: Data, since: Double)?, turn = 0, status: Int32?, reading = true
        var buffer = [UInt8](repeating: 0, count: 65_536)
        while true {
            var polls = [pollfd(fd: master, events: Int16(typed.isEmpty ? POLLIN : POLLIN | POLLOUT), revents: 0),
                         pollfd(fd: wake.read, events: Int16(POLLIN), revents: 0),
                         // Keys typed after Ctrl+V wait for its answer, so they stay in order.
                         pollfd(fd: reading && held == nil && typed.isEmpty && waiting.isEmpty ? input : -1, events: Int16(POLLIN), revents: 0)]
            let left = held.map { max(0, limit - (ProcessInfo.processInfo.systemUptime - $0.since)) }
            _ = poll(&polls, 3, status != nil ? 20 : left.map { Int32($0 * 1000) + 1 } ?? -1)

            let count = read(master, &buffer, buffer.count)
            if count > 0 { put(buffer[..<count]) } else if status != nil {
                events.withLock { _ in finished.store(true, ordering: .relaxed) }
                return status ?? 127
            }
            if polls[1].revents != 0 { while read(wake.read, &buffer, buffer.count) > 0 {} }
            for event in events.withLock({ queue in defer { queue = [] }; return queue }) {
                switch event {
                case .resized: resize()
                case .ended(let code): status = code
                case .pasted(let number, let text):
                    guard number == turn, let key = held?.key else { continue }
                    (typed, held) = (text ?? key, nil)
                }
            }
            if let key = held?.key, left == 0 { (typed, held) = (key, nil) }
            if polls[2].revents != 0 {
                let count = read(input, &buffer, buffer.count)
                if count > 0 {
                    waiting = Data(buffer[..<count])
                } else if count == 0 || (errno != EINTR && errno != EAGAIN) { reading = false }
            }
            if held == nil, typed.isEmpty, !waiting.isEmpty {
                turn += 1
                let now = ProcessInfo.processInfo.systemUptime, done: Answer = { [turn] in self.post(.pasted(turn, $0)) }
                switch side {
                case .mac(let ask):
                    if Self.pasteKeys.contains(waiting) { held = (waiting, now); ask(waiting, done) } else { typed = waiting }
                    waiting = Data()
                case .other(let ask):
                    switch reader.next(&waiting) {
                    case .typed(let keys): typed = keys
                    case .image(let image, let key): held = (key, now); ask(image, done)
                    case nil: break
                    }
                }
            }
            if !typed.isEmpty {
                let count = typed.withUnsafeBytes { write(master, $0.baseAddress, $0.count) }
                if count > 0 { typed = typed.dropFirst(count) }
            }
        }
    }

    private func put(_ bytes: ArraySlice<UInt8>) {
        var rest = bytes
        while !rest.isEmpty {
            let count = rest.withUnsafeBytes { write(output, $0.baseAddress, $0.count) }
            if count > 0 { rest = rest.dropFirst(count); continue }
            guard errno == EINTR || errno == EAGAIN else { return }
            var ready = pollfd(fd: output, events: Int16(POLLOUT), revents: 0)
            _ = poll(&ready, 1, 1000)
        }
    }
}
