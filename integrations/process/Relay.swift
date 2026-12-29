import Foundation
import Operations
import Synchronization
#if os(Linux)
import CLinux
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

    /// The status when a connection that worked stopped working. No program ends with it.
    package static let lost: Int32 = -1
    /// The same, when SSH still ran but nothing answered.
    package static let silent: Int32 = -2
    /// Seconds between questions to the other machine, and from the first one without an answer until a line says so and
    /// until this gives up.
    package struct Patience: Sendable {
        let ask, warn, end: Double
        package init(ask: Double = 5, warn: Double = 8, end: Double = 30) { (self.ask, self.warn, self.end) = (ask, warn, end) }
    }
    private let patience: Patience

    /// Returns at once. `ended` gets the exit status after the last output is written, on another thread.
    package static func start(_ arguments: [String], input: Int32 = 0, output: Int32 = 1, limit: Double = 20,
                              patience: Patience = Patience(), side: Side, ended: @escaping @Sendable (Int32) -> Void) throws {
        let relay = try Relay(input, output, limit, patience)
        let pid: pid_t
        do { pid = try relay.spawn(arguments) } catch { relay.finish(); throw error }
        var state = termios()
        if tcgetattr(input, &state) == 0 {
            original.withLock { $0 = (input, state) }
            cfmakeraw(&state)
            tcsetattr(input, TCSADRAIN, &state)
        }
        Thread.detachNewThread { relay.post(.ended(Platform.wait(pid))) }
        Thread.detachNewThread {
            let resize = DispatchSource.makeSignalSource(signal: SIGWINCH, queue: .global())
            resize.setEventHandler { relay.post(.resized) }
            resize.resume()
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

    private init(_ input: Int32, _ output: Int32, _ limit: Double, _ patience: Patience) throws {
        (self.input, self.output, self.limit, self.patience) = (input, output, limit, patience)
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
        // The program must open the terminal itself, after its session starts, or macOS gives it none:
        // no word of a new size, no Ctrl+C and nowhere to ask for a passphrase.
        let own = ["/bin/sh", "-c", #"exec <>"$0" >&0 2>&0; exec "$@""#, String(cString: name)]
        var env = ProcessInfo.processInfo.environment
        env["TMUX"] = nil
        return try Platform.spawn("/usr/bin/env", own + arguments, env: env, actions: &actions, attributes: &attributes)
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

    /// Says on the last line that nothing comes back. The next full redraw takes it away.
    private func warn(_ left: Int) {
        var size = winsize()
        guard ioctl(output, UInt(TIOCGWINSZ), &size) == 0, size.ws_row > 0 else { return }
        let text = " No answer. Giving up in \(left) s. Ctrl+C leaves now. ".prefix(Int(size.ws_col))
        // The first byte ends an escape sequence that was cut off.
        put(ArraySlice("\u{18}\u{1B}7\u{1B}[\(size.ws_row);1H\u{1B}[0;7m\(text)\u{1B}[0m\u{1B}[K\u{1B}8".utf8))
    }

    /// Two new sizes make the program draw everything again. Close together, they would arrive as none.
    private func redraw() {
        var size = winsize()
        guard ioctl(output, UInt(TIOCGWINSZ), &size) == 0, size.ws_row > 1 else { return }
        size.ws_row -= 1
        _ = ioctl(master, UInt(TIOCSWINSZ), &size)
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) { self.post(.resized) }
    }

    private func loop(_ side: Side) -> Int32 {
        let asks = if case .mac = side { true } else { false }
        // Nothing is asked before the other relay says it is there: until then SSH itself may be reading what is typed.
        var answers = false, unanswered: Double?, asked = 0.0, warned = 0, gaveUp = false, wrote = 0.0
        if !asks { put([Paste.answer]) }
        var typed = Data(), waiting = Data(), reader = Paste.Reader(), held: (key: Data, since: Double)?, turn = 0, status: Int32?, reading = true
        var buffer = [UInt8](repeating: 0, count: 65_536)
        while true {
            var polls = [pollfd(fd: master, events: Int16(typed.isEmpty ? POLLIN : POLLIN | POLLOUT), revents: 0),
                         pollfd(fd: wake.read, events: Int16(POLLIN), revents: 0),
                         // Keys typed after Ctrl+V wait for its answer, so they stay in order.
                         pollfd(fd: reading && held == nil && typed.isEmpty && waiting.isEmpty ? input : -1, events: Int16(POLLIN), revents: 0)]
            let left = held.map { max(0, limit - (ProcessInfo.processInfo.systemUptime - $0.since)) }
            let check = warned != 0 ? min(1, patience.ask) : max(0, patience.ask - (ProcessInfo.processInfo.systemUptime - asked))
            let wait = [left, asks && answers ? check : nil].compactMap { $0 }.min()
            // Nothing announces what is already read: the rest of a piece that held keys and a question.
            let ready = held == nil && typed.isEmpty && !waiting.isEmpty
            _ = poll(&polls, 3, ready ? 0 : status != nil ? 20 : wait.map { Int32($0 * 1000) + 1 } ?? -1)

            let count = read(master, &buffer, buffer.count), time = ProcessInfo.processInfo.systemUptime
            if count > 0 {
                put(buffer[..<count])
                (unanswered, wrote) = (nil, time)
                if asks, !answers, buffer[..<count].contains(Paste.answer) { answers = true }
                if warned != 0 { warned = 0; redraw() }
            } else if let status {
                events.withLock { _ in finished.store(true, ordering: .relaxed) }
                // 255 is SSH's own failure.
                return answers && status == 255 ? Self.lost : status
            }
            if asks, answers, status == nil {
                let silent = unanswered.map { time - $0 } ?? 0
                if silent >= patience.end { gaveUp = true } else if silent >= patience.warn {
                    let left = Int((patience.end - silent).rounded(.up))
                    if left != warned { warned = left; warn(left) }
                }
                if typed.isEmpty, held == nil, time - asked >= patience.ask { (typed, asked, unanswered) = (Paste.ping, time, unanswered ?? time) }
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
                    if warned != 0, [Data([3]), Data("\u{1B}[99;5u".utf8)].contains(waiting) { gaveUp = true }
                } else if count == 0 || (errno != EINTR && errno != EAGAIN) { reading = false }
            }
            // Closing its terminal, which comes next, hangs up on SSH.
            if gaveUp {
                events.withLock { _ in finished.store(true, ordering: .relaxed) }
                return Self.silent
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
                    // Output of the last second answers by itself, and this byte could split it.
                    case .ping: if now - wrote > 1 { put([Paste.answer]); wrote = now }
                    case nil: break
                    }
                }
            }
            if !typed.isEmpty {
                let count = typed.withUnsafeBytes { write(master, $0.baseAddress, $0.count) }
                // A large image can keep the answer waiting.
                if count > 0 { typed = typed.dropFirst(count); if count > 1024, unanswered != nil { unanswered = ProcessInfo.processInfo.systemUptime } }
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
