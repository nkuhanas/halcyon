import Foundation
import Operations
import ProcessLaunch
import Scopes
import Synchronization

/// Shows `Home` on this terminal, does what it asks for, and comes back when that ends.
@MainActor
final class Screen {
    private enum Next { case quit, machine(String), show(group: String, window: String?), signIn(context: String, account: String) }

    private let machine: ScopeMachine, key: String?, userHome: String
    private var home: Home, next: Next?, last = "", reading = false
    private static var saved: termios?
    private nonisolated static let identities = Mutex<(known: [String: String], asked: Set<String>)>(([:], []))

    /// Set when another machine's `hal` opened this one. That one connects to machines, and this one asks it to.
    private let fleet: Fleet?

    init(_ machine: ScopeMachine, scope: String?, only: Bool, deltas: Bool = false, key: String?, home userHome: String) {
        (self.machine, self.key, self.userHome, fleet) = (machine, key, userHome, only ? nil : Fleet.given)
        home = Home(machines: fleet?.names ?? [machine.hostname] + machine.machines, own: fleet?.own ?? 0,
                    directory: ScopeRegistry.canonical(folder(".")), scope: scope, only: only, deltas: deltas)
    }

    func run(on host: String? = nil) throws -> Int32 {
        Terminal.begin()
        defer { Terminal.end() }
        let names = [machine.hostname] + machine.machines
        let view = String(UUID().uuidString.lowercased().prefix(8))
        var going = host, tries = 0
        // The connection to this window broke while it showed a scope's tabs, so it goes back there.
        var back = fleet.flatMap { tmux(["show-options", "-gqv", "@view-\($0.view)"]) }.flatMap { $0.isEmpty || tmux(["has-session", "-t", "=\($0)"]) == nil ? nil : $0 }
        while true {
            let status: Int32, name: String, step = back.map { Next.show(group: $0, window: nil) } ?? visit(going)
            back = nil
            switch step {
            case .quit: return fleet == nil ? 0 : Fleet.quit
            case .machine(let host):
                if let fleet { return fleet.status(for: host) }
                going = nil
                (status, name) = (try connect(host, [], machine, fleet: Fleet(names: names, own: names.firstIndex(of: host) ?? 0, view: view)), host)
                if status == Relay.lost || status == 255 && home.lost?.host == host {
                    tries = status == Relay.lost ? 0 : tries + 1
                    // Only a key-only alias is tried unasked. Another machine can want Touch ID.
                    home.lose(host, again: machine.hosts[host] == nil ? nil : Date(timeIntervalSinceNow: Double(min(15, 1 << min(tries, 4)))))
                    continue
                }
                home.returned()
                if status == Fleet.quit { return 0 }
                if let index = Fleet.index(status), names.indices.contains(index) {
                    going = index == 0 ? nil : names[index]
                    continue
                }
            case .signIn(let context, let account):
                // `halcyon account login` opens a shell for the vendor's own sign-in. How that shell ends says nothing.
                _ = try Terminal.run([Bundle.main.executableURL?.resolvingSymlinksInPath().path ?? "halcyon", "account", "login", context, account])
                Self.identities.withLock { $0.asked.remove("\(context)/\(account)"); $0.known["\(context)/\(account)"] = nil }
                continue
            case .show(let group, let window):
                if let fleet { _ = tmux(["set-option", "-g", "@view-\(fleet.view)", group]) }
                (status, name) = (try show(group, window, machine), group)
                if let fleet, status == 0 { _ = tmux(["set-option", "-gu", "@view-\(fleet.view)"]) }
                if insideHalcyon { return status }
            }
            // 130: an older hal on another machine, left with Esc or Ctrl-C.
            guard status != 0, status != 130 else { continue }
            Terminal.write("\r\n\(name) ended with status \(status). Press Enter to go back. ")
            _ = readLine()
        }
    }

    // MARK: One visit

    private func visit(_ host: String?) -> Next {
        (next, last) = (host.map(Next.machine), "")
        if let host { home.connect(host) }
        Self.enter()
        // While SSH connects, this screen stays and says so. The other machine's hal then draws over it.
        defer { Self.leave(keep: home.connecting != nil) }
        let input = DispatchSource.makeReadSource(fileDescriptor: 0, queue: .main)
        input.setEventHandler { [unowned self] in MainActor.assumeIsolated { read() } }
        let resize = DispatchSource.makeSignalSource(signal: SIGWINCH, queue: .main)
        resize.setEventHandler { [unowned self] in MainActor.assumeIsolated { last = ""; draw() } }
        // Tabs open, wait and end elsewhere, so what is shown is asked for again while it is shown.
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now(), repeating: home.lost?.again == nil ? 2 : 1, leeway: .milliseconds(200))
        timer.setEventHandler { [unowned self] in MainActor.assumeIsolated {
            if next == nil, let lost = home.lost, let again = lost.again, again <= Date() { home.connect(lost.host); next = .machine(lost.host) }
            draw()
            refresh()
        } }
        defer { input.cancel(); resize.cancel(); timer.cancel() }
        input.resume(); resize.resume(); timer.resume()
        draw()
        Terminal.wait { next != nil }
        return next ?? .quit
    }

    private static func enter() {
        var mode = termios()
        if tcgetattr(0, &mode) == 0 {
            saved = mode
            cfmakeraw(&mode)
            tcsetattr(0, TCSADRAIN, &mode)
        }
        Terminal.write("\u{1b}[?1049h\u{1b}[?25l\u{1b}[2J\u{1b}]2;Halcyon\u{1b}\\")
    }

    static func leave(keep: Bool = false) {
        guard var mode = saved else { return }
        saved = nil
        // A kept screen shows what SSH asks or reports on its last line.
        Terminal.write(keep ? "\u{1b}[\(Terminal.size.height);1H\u{1b}[?25h" : "\u{1b}[?25h\u{1b}[?1049l")
        tcsetattr(0, TCSADRAIN, &mode)
    }

    private func draw() {
        let size = Terminal.size
        let frame = home.draw(width: size.width, height: size.height).joined(separator: "\r\n")
        guard frame != last else { return }
        // One update for the terminal, so a frame never shows half drawn.
        Terminal.write("\u{1b}[?2026h" + (last.isEmpty ? "\u{1b}[2J" : "") + "\u{1b}[H" + frame + "\u{1b}[?2026l")
        last = frame
    }

    private func read() {
        var bytes = [UInt8](repeating: 0, count: 4096)
        var count = Foundation.read(0, &bytes, bytes.count)
        guard count > 0 else { if count == 0 || errno != EINTR { next = .quit }; return }
        // Over a slow connection an arrow key's Esc can arrive before the rest of it.
        var more = pollfd(fd: 0, events: Int16(POLLIN), revents: 0)
        if bytes[count - 1] == 0x1B, poll(&more, 1, 50) == 1 {
            count += max(0, bytes.withUnsafeMutableBytes { Foundation.read(0, $0.baseAddress! + count, $0.count - count) })
        }
        for key in Home.keys(String(decoding: bytes[..<count], as: UTF8.self)) {
            guard next == nil else { return }
            if let action = home.press(key) { perform(action) }
        }
        draw()
    }

    private func perform(_ action: Home.Action) {
        do {
            switch action {
            case .quit: next = .quit
            case .machine(let host):
                if fleet == nil { home.connect(host) }
                next = .machine(host)
            case .show(let group, let window): next = .show(group: group, window: window)
            case .open(let scope, let choice):
                var params: [String: Any] = ["scope": scope]
                if choice == Picker.shell { params["agent"] = "shell" }
                if choice.hasPrefix(Picker.account) { params["account"] = String(choice.dropFirst(Picker.account.count)) }
                if choice.hasPrefix(Picker.ssh) { (params["agent"], params["host"]) = ("ssh", String(choice.dropFirst(Picker.ssh.count))) }
                if choice.hasPrefix(Picker.delta) { (params["agent"], params["file"]) = (Picker.deltas, String(choice.dropFirst(Picker.delta.count))) }
                let reply = try call(machine, "session.open", params, key: key)
                next = .show(group: text(reply["tmux"]), window: reply["window"] as? String)
            case .close(let session):
                _ = try call(machine, "session.close", ["session": session], key: key)
                refresh()
            case .makeFolder(let path):
                try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: false)
                home.done(action)
            case .createScope(let path, let context):
                let target = URL(filePath: path, directoryHint: .isDirectory)
                _ = try ScopeCreation.create(slug: target.lastPathComponent, context: context, remote: nil, machine: machine,
                                             now: Date(), git: git, in: target.deletingLastPathComponent())
                home.done(action)
                refresh()
            case .createContext(let id):
                try ScopeRegistry.create(id, machine)
                home.done(action)
                refresh()
            case .move(let scope, let context):
                let path = URL(filePath: scope, directoryHint: .isDirectory)
                let old = try ScopeRegistry.unassign(path, machine)
                do { try ScopeRegistry.assign(path, to: context, machine) } catch { try? ScopeRegistry.assign(path, to: old, machine); throw error }
                home.done(action)
                refresh()
            case .addAccount(let context, let vendor, let id):
                _ = try addAccount(id, to: context, vendor: vendor, kind: "subscription", home: nil, background: true, machine)
                next = .signIn(context: context, account: id)
            case .login(let context, let account): next = .signIn(context: context, account: account)
            }
        } catch {
            home.notice = "\(error)"
        }
    }

    // MARK: What is shown

    private func refresh() {
        guard !reading else { return }
        reading = true
        DispatchQueue.global().async { [machine, key, userHome] in
            // Made here and handed over once.
            nonisolated(unsafe) let state = Self.state(machine, key: key, home: userHome)
            DispatchQueue.main.async { MainActor.assumeIsolated { [self] in
                reading = false
                home.update(state)
                if Self.saved != nil { draw() }
            } }
        }
    }

    private nonisolated static func state(_ machine: ScopeMachine, key: String?, home: String) -> Home.State {
        var state = Home.State()
        do {
            let status = try call(machine, "status", [:], key: key)
            state.sessions = try call(machine, "sessions.list", ["all": true], key: key)["sessions"] as? [[String: Any]] ?? []
            state.accounts = (status["contexts"] as? [String: [String: Any]] ?? [:]).mapValues { $0["accounts"] as? [[String: Any]] ?? [] }
            state.limits = status["limits"] as? [[String: Any]] ?? []
            state.scopes = try scopes(machine)
            state.contexts = try ScopeRegistry.contexts(machine)
            // A key-only alias for a machine is how to reach it, not another host.
            state.hosts = sshHosts(home + "/.ssh/config", home: home).filter { !machine.hosts.values.contains($0) }
        } catch {
            state.problem = "\(error)"
        }
        // Asking a vendor who is signed in takes a moment, so each account is asked once and shows when it answers.
        for (context, accounts) in state.accounts {
            for id in accounts.compactMap({ $0["id"] as? String }) where identities.withLock({ $0.asked.insert("\(context)/\(id)").inserted }) {
                DispatchQueue.global().async {
                    let reply = try? call(machine, "account.status", ["context": context, "account": id], key: key)
                    let text = reply.map { $0["signedIn"] as? Bool == true ? $0["identity"] as? String ?? "signed in" : "not signed in" }
                    identities.withLock { $0.known["\(context)/\(id)"] = text }
                }
            }
        }
        state.identities = identities.withLock { $0.known }
        return state
    }
}

/// The machines `hal` moves between, handed to the one it opens. That one answers with its exit status:
/// where to go next, or that the owner quit.
struct Fleet {
    static let quit: Int32 = 199
    private static let first: Int32 = 200
    let names: [String], own: Int
    /// Which window this is, so that it finds its place again after a lost connection.
    let view: String

    /// What the `hal` that opened this one said, once: programs started from here must not see it.
    @MainActor static let given: Fleet? = {
        let environment = ProcessInfo.processInfo.environment
        for name in ["HALCYON_MACHINES", "HALCYON_MACHINE", "HALCYON_VIEW"] { unsetenv(name) }
        let names = (environment["HALCYON_MACHINES"] ?? "").split(separator: ",").map(String.init)
        guard names.count <= 50, let own = names.firstIndex(of: environment["HALCYON_MACHINE"] ?? ""), own > 0,
              let view = environment["HALCYON_VIEW"], Paste.link(view) else { return nil }
        return Fleet(names: names, own: own, view: view)
    }()

    /// 255 is SSH's own failure, so the list stays well under it.
    func status(for host: String) -> Int32 { Self.first + Int32(names.firstIndex(of: host) ?? 0) }
    static func index(_ status: Int32) -> Int? { (first..<first + 50).contains(status) ? Int(status - first) : nil }
}

/// This machine's scopes that belong to a Context.
func scopes(_ machine: ScopeMachine) throws -> [Picker.Scope] {
    ScopeDiscovery.scan(machine, contexts: try ScopeRegistry.contexts(machine)).compactMap { scope in
        guard scope.exists, let context = scope.context else { return nil }
        return Picker.Scope(path: ScopeRegistry.canonical(scope.path), name: scope.name, context: context, branch: scope.branch ?? "—")
    }
}
