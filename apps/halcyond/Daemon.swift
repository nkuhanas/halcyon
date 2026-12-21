import Foundation
#if os(macOS)
import HalcyonActivity
#endif
import Operations
import Scopes

/// halcyond: one writer for this machine's ledgers. It owns no agent process, so it can restart freely.
@MainActor
final class Daemon {
    static let version = "0.1.0"
    let home = URL(filePath: System.home, directoryHint: .isDirectory)
    let machine: ScopeMachine
    var engines: [String: Engine] = [:]
    var watchers: [String: [any DispatchSourceProtocol]] = [:]
    var clients: [Int32: Client] = [:]
    var listener: (any DispatchSourceProtocol)?
    var timer: (any DispatchSourceTimer)?
    var lastHousekeeping = 0.0
    /// Who each account was signed in as when last asked, for session status lines. Kept in memory only.
    var identities: [String: String] = [:]

    final class Client {
        let fd: Int32
        var buffer = Data()
        var source: (any DispatchSourceRead)?
        init(_ fd: Int32) { self.fd = fd }
    }

    init() throws {
        machine = try ScopeMachine.load(home: home, hostname: ScopeMachine.localHostname)
    }

    var settings: URL { machine.settings }
    func evidence(_ context: String) -> URL { settings.appending(path: "evidence/\(context)", directoryHint: .isDirectory) }
    func folder(_ context: String, attempt: String) -> URL { evidence(context).appending(path: "attempts/\(attempt)", directoryHint: .isDirectory) }
    func folder(_ context: String, session: String) -> URL { evidence(context).appending(path: "sessions/\(session)", directoryHint: .isDirectory) }

    // MARK: Contexts

    func contexts() -> [String: [String]] { (try? ScopeRegistry.contexts(machine)) ?? [:] }

    func engine(_ context: String) throws -> Engine {
        if let engine = engines[context] { return engine }
        guard contexts()[context] != nil else { throw Failure("no Context \(context)") }
        let path = try FileManager.default.folder(settings.appending(path: "ledgers")).appending(path: "\(context).sqlite")
        let engine = try Engine(ledger: try Ledger(path: path), context: context, machine: machine.hostname)
        engines[context] = engine
        return engine
    }

    func allEngines() -> [Engine] { contexts().keys.sorted().compactMap { try? engine($0) } }

    func accounts(_ context: String) -> [Account] {
        let top = (try? ScopeRegistry.settings(context, machine)) ?? [:]
        return (top["accounts"] as? [[String: Any]] ?? []).compactMap(Account.init)
    }

    func capacitySettings(_ context: String) -> (reserve: [String: Double], switching: Bool) {
        let capacity = ((try? ScopeRegistry.settings(context, machine)) ?? [:])["capacity"] as? [String: Any] ?? [:]
        var reserve = Defaults.reserve
        for (key, value) in capacity["reserve"] as? [String: Any] ?? [:] { reserve[key] = (value as? NSNumber)?.doubleValue }
        return (reserve, capacity["switching"] as? Bool ?? true)
    }

    func routes(_ context: String, names: [String]) -> [String: String] {
        let all = ((try? ScopeRegistry.settings(context, machine)) ?? [:])["routes"] as? [String: [String: String]] ?? [:]
        var out: [String: String] = [:]
        for name in names { for (key, value) in all[name] ?? [:] { out[key] = value.hasPrefix("~/") ? home.path + value.dropFirst(1) : value } }
        return out
    }

    /// A scope by path or name, with its Context.
    func resolve(_ text: String?) throws -> (path: String, context: String) {
        guard let text, !text.isEmpty else { throw Failure("a scope is required") }
        let all = contexts()
        if text.hasPrefix("/") || text.hasPrefix("~") || text.hasPrefix(".") {
            let url = URL(filePath: text.hasPrefix("~/") ? home.path + text.dropFirst(1) : text, directoryHint: .isDirectory)
            let path = ScopeRegistry.canonical(url)
            guard let context = ScopeRegistry.context(of: url, in: all) else { throw Failure("\(path) is not assigned to a Context") }
            return (path, context)
        }
        let matches = ScopeDiscovery.scan(machine, contexts: all).filter { $0.name == text && $0.context != nil }
        guard matches.count == 1, let scope = matches.first, let context = scope.context else {
            throw Failure(matches.isEmpty ? "no scope named \(text) in a Context" : "\(text) names more than one scope; give its path")
        }
        return (ScopeRegistry.canonical(scope.path), context)
    }

    func engine(scope: String) throws -> Engine {
        guard let context = ScopeRegistry.context(of: URL(filePath: scope), in: contexts()) else { throw Failure("\(scope) has no Context") }
        return try engine(context)
    }

    // MARK: Serving

    func serve() throws {
        #if os(macOS)
        if ProcessInfo.processInfo.environment["HALCYON_ACTIVITY"] != "off" { Activity.start(.operations) }
        #endif
        let fm = FileManager.default
        _ = try fm.folder(settings)
        // Bounded log: the LaunchAgent appends standard error here; keep one previous file.
        let log = try fm.folder(settings.appending(path: "logs")).appending(path: "halcyond.log")
        if ((try? fm.attributesOfItem(atPath: log.path)[.size]) as? Int ?? 0) > 5 << 20 {
            try? fm.removeItem(atPath: log.path + ".1")
            try? fm.moveItem(atPath: log.path, toPath: log.path + ".1")
        }
        for engine in allEngines() { try adopt(engine) }
        // A client can be gone before its connection is accepted, and macOS then refuses the socket's own setting for this.
        // Children start with default signals.
        signal(SIGPIPE, SIG_IGN)
        try listen()
        FileHandle.standardError.write(Data("\(ISO8601DateFormatter().string(from: Date())) started, pid \(getpid())\n".utf8))
        tick()
        dispatchMain()
    }

    func listen() throws {
        let path = Wire.socket(settings).path
        if let client = try? WireClient(socket: Wire.socket(settings), timeout: 2), client.hello["pid"] as? Int != Int(getpid()) {
            throw Failure("another halcyond is already serving \(path)")
        }
        guard path.utf8.count < MemoryLayout.size(ofValue: sockaddr_un().sun_path) else { throw Failure("socket path too long: \(path)") }
        unlink(path)
        let fd = Platform.streamSocket()
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Array(path.utf8)) }
        let old = umask(0o177)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        umask(old)
        guard bound == 0, socketListen(fd) == 0 else { throw Failure("cannot listen on \(path)") }
        chmod(path, 0o600)
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        source.setEventHandler { MainActor.assumeIsolated { self.accept(fd) } }
        source.resume()
        listener = source
    }

    func accept(_ server: Int32) {
        let fd = socketAccept(server)
        guard fd >= 0 else { return }
        Platform.surviveClosed(fd)
        let client = Client(fd)
        clients[fd] = client
        var epochs: [String: Any] = [:], generations: [String: Any] = [:]
        for engine in allEngines() {
            epochs[engine.context] = engine.epoch
            generations[engine.context] = engine.generation
        }
        send(fd, ["magic": Wire.magic, "min": 1, "max": Wire.version, "version": Self.version, "machine": machine.hostname,
                  "pid": Int(getpid()), "generations": generations, "epochs": epochs,
                  "features": ["jobs", "sessions", "escalations", "responsibilities", "capacity", "delegations", "evidence", "snapshots", "journal"]])
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        source.setEventHandler { MainActor.assumeIsolated { self.read(fd) } }
        source.setCancelHandler { close(fd) }
        source.resume()
        client.source = source
    }

    func read(_ fd: Int32) {
        guard let client = clients[fd] else { return }
        var chunk = [UInt8](repeating: 0, count: 65536)
        let count = socketRead(fd, &chunk)
        guard count > 0 else { drop(fd); return }
        client.buffer.append(contentsOf: chunk[0..<count])
        while let end = client.buffer.firstIndex(of: 10) {
            let line = client.buffer[client.buffer.startIndex..<end]
            client.buffer.removeSubrange(client.buffer.startIndex...end)
            handle(fd, line)
        }
        if client.buffer.count > Wire.frameLimit {
            send(fd, ["error": ["message": "frame larger than \(Wire.frameLimit) bytes"]])
            drop(fd)
        }
    }

    func drop(_ fd: Int32) {
        clients.removeValue(forKey: fd)?.source?.cancel()
    }

    func send(_ fd: Int32, _ value: [String: Any]) {
        var data = Data((jsonText(value) + "\n").utf8)
        while !data.isEmpty {
            let written = data.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
            guard written > 0 else { return }
            data.removeFirst(written)
        }
    }

    func handle(_ fd: Int32, _ line: Data) {
        guard let message = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any], let method = message["method"] as? String else {
            send(fd, ["error": ["message": "not a JSON-RPC request"]])
            return
        }
        let id = message["id"] ?? NSNull()
        let params = message["params"] as? [String: Any] ?? [:]
        do {
            let principal = try identify(fd, params)
            let result = try dispatch(method, params, principal)
            send(fd, ["id": id, "result": result])
        } catch {
            send(fd, ["id": id, "error": ["message": "\(error)"]])
        }
        tick()
    }

    // MARK: Principals

    /// A process inside an attempt is that attempt's identity, whatever it claims. A key names an enrolled agent.
    /// Anything else through the CLI is the owner.
    func identify(_ fd: Int32, _ params: [String: Any]) throws -> Principal {
        if let pid = System.peer(fd) {
            let chain = Set(System.ancestry(pid))
            for engine in allEngines() {
                for row in try engine.ledger.rows("SELECT a.id, a.pid, a.pid_start, j.scope FROM attempts a JOIN jobs j ON j.id=a.job WHERE a.state IN ('starting','running') AND a.pid IS NOT NULL") {
                    guard let runner = row["pid"]?.int, chain.contains(pid_t(runner)), System.alive(pid_t(runner), start: row["pid_start"]?.real) else { continue }
                    let holder = "identity:" + ScopeName.of(URL(filePath: row["scope"]?.text ?? ""))
                    let delegation = try engine.delegation(holder: holder)
                    return Principal(id: holder, method: .runner, delegation: delegation?["id"]?.text, revision: delegation?["revision"]?.int,
                                     attempt: row["id"]?.text)
                }
            }
        }
        if let key = params["key"] as? String {
            let hash = Keys.hash(key)
            for engine in allEngines() {
                if let row = try engine.delegation(keyHash: hash) {
                    return Principal(id: row["holder"]?.text ?? "", method: .key, delegation: row["id"]?.text, revision: row["revision"]?.int, attempt: nil)
                }
            }
            throw Failure("the key matches no live delegation")
        }
        return .owner
    }

    func authorize(_ principal: Principal, _ operation: OperationKind, _ engine: Engine, scope: String?) throws {
        if let reason = try engine.authorize(principal, operation, scope: scope) {
            try engine.journal("denied", principal, scope ?? engine.context, ["operation": operation.rawValue, "reason": reason])
            throw Failure("denied: \(reason)")
        }
    }

    // MARK: Waking

    func tick() {
        timer?.cancel()
        timer = nil
        let now = Date().timeIntervalSince1970
        var wake = now + 3600
        for engine in allEngines() {
            do {
                for row in try engine.expire() { deliver(engine, row) }
                for job in try engine.fireDue() { journalActivity(.jobStarted, job: job) }
                for id in try engine.overdue() {
                    if let pid = try engine.attempt(id)?["pid"]?.int { kill(pid_t(pid), SIGTERM) }
                    try engine.finish(id, .startTimeout, error: "not running after \(Int(Defaults.startTimeout)) s", uncertain: true)
                    unwatch(id)
                }
                let survivors = try self.survivors(engine)
                let (reserve, switching) = capacitySettings(engine.context)
                for launch in try engine.admit(accounts: accounts(engine.context), reserve: reserve, survivors: survivors, switching: switching) {
                    start(engine, launch)
                }
                if let next = try engine.nextWake() { wake = min(wake, next) }
            } catch {
                _ = try? engine.journal("error", .internal, engine.context, ["error": "\(error)"])
                wake = min(wake, now + 60)
            }
        }
        if now - lastHousekeeping > 6 * 3600 {
            lastHousekeeping = now
            housekeeping()
        }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + max(1, min(wake - now, 3600)))
        timer.setEventHandler { MainActor.assumeIsolated { self.tick() } }
        timer.resume()
        self.timer = timer
    }

    /// Lost attempts whose agent processes remain hold their environment until none remains.
    func survivors(_ engine: Engine) throws -> Set<String> {
        var out = Set<String>()
        for row in try engine.ledger.rows("SELECT id, survivor FROM attempts WHERE survivor IS NOT NULL") {
            guard let id = row["id"]?.text, let pid = row["survivor"]?.int else { continue }
            if kill(pid_t(pid), 0) == 0 { out.insert(id) } else { try engine.ledger.run("UPDATE attempts SET survivor=NULL WHERE id=?", [.text(id)]) }
        }
        return out
    }

    func journalActivity(_ event: ActivityEvent, job: String? = nil, level: Severity = .info, reason: Cause = .none) {
        Activity.record(level, event, reason)
    }
}

enum Keys {
    /// The ledger keeps only the key's hash. The key file the owner hands to the agent is the secret.
    static func hash(_ key: String) -> String { hash(Data(key.utf8)) }
    static func hash(_ data: Data) -> String { Platform.sha256(data) }

    static func make() -> String {
        // The system's cryptographic generator on both platforms.
        (0..<32).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
    }
}
