import Foundation
import Operations
import ProcessLaunch
import Scopes
import Synchronization
#if os(macOS)
import AppKit
#else
import CLinux
#endif

// Offline checks for agent operations (D57): the engine, admission, schedules and delegations,
// then the real halcyond against fixture agents in a temporary home, with its own tmux socket.
// No live desktop, network, real agent or credential is used. The same binary is the fixture agent.

struct Failure: Error, CustomStringConvertible { let description: String }

func require(_ condition: @autoclosure () throws -> Bool, _ message: @autoclosure () -> String) throws {
    guard try condition() else { throw Failure(description: message()) }
}

func fails(_ message: String, _ body: () throws -> Void) throws {
    do { try body() } catch { return }
    throw Failure(description: "expected a failure: \(message)")
}

func wait(_ what: String, _ seconds: Double = 20, _ condition: () throws -> Bool) throws {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end {
        if (try? condition()) == true { return }
        usleep(100_000)
    }
    throw Failure(description: "timed out waiting for \(what)")
}

#if os(Linux)
let temporary = "/tmp"
#else
let temporary = "/private/tmp"
#endif

/// Free, so the fixture's own `kill` does not shadow it.
func destroy(_ pid: pid_t) { kill(pid, SIGKILL) }

// MARK: Fixture agents

func plan(_ text: String) -> String {
    guard let range = text.range(of: "FIXTURE:") else { return "succeed" }
    let spec = text[range.upperBound...].split(separator: " ").first.map(String.init) ?? "succeed"
    let attempt = ProcessInfo.processInfo.environment["HALCYON_ATTEMPT"].flatMap { $0.split(separator: "-").last.map(String.init) } ?? "a1"
    for part in spec.split(separator: ",") where part.contains("=") {
        let pair = part.split(separator: "=")
        if pair[0] == attempt { return String(pair[1]) }
    }
    return spec.contains("=") ? "succeed" : spec
}

func say(_ value: [String: Any]) {
    print(jsonText(value))
    fflush(nil)
}

func home() -> String { ProcessInfo.processInfo.environment["HOME"] ?? "" }

func shell(_ arguments: [String], cwd: String) {
    let task = Process()
    task.executableURL = URL(filePath: "/usr/bin/env")
    task.arguments = arguments
    task.currentDirectoryURL = URL(filePath: cwd)
    task.standardOutput = FileHandle.nullDevice
    task.standardError = FileHandle.nullDevice
    try? task.run()
    task.waitUntilExit()
}

func fakeClaude() -> Never {
    if CommandLine.arguments.dropFirst(2).first == "auth" {
        say(["loggedIn": true, "authMethod": "claude.ai", "email": "a#b@example.invalid", "orgName": "Studio", "subscriptionType": "max"])
        exit(0)
    }
    // A session's terminal: stay open, as the real one does.
    if CommandLine.arguments.contains("--settings"), !CommandLine.arguments.contains("stream-json") { while true { sleep(60) } }
    var prompt = ""
    while let line = readLine() {
        let message = jsonObject(line)
        let content = ((message["message"] as? [String: Any])?["content"] as? [[String: Any]]) ?? []
        prompt += content.compactMap { $0["text"] as? String }.joined()
    }
    let mode = plan(prompt)
    let session = UUID().uuidString.lowercased()
    let cwd = FileManager.default.currentDirectoryPath
    say(["type": "system", "subtype": "init", "session_id": session, "claude_code_version": "fixture",
         "apiKeySource": mode == "mismatch" ? "ANTHROPIC_API_KEY" : ProcessInfo.processInfo.environment["FAKE_KEY_SOURCE"] ?? "none"])
    let folder = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"] ?? home() + "/.claude"
    let transcript = ClaudeStream.transcript(folder: folder, cwd: cwd, session: session)
    try? FileManager.default.createDirectory(atPath: (transcript as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    try? Data((jsonText(["prompt": prompt, "mode": mode]) + "\n").utf8).write(to: URL(filePath: transcript))
    let result = { (error: Bool, text: String) in
        say(["type": "result", "subtype": error ? "error_during_execution" : "success", "is_error": error, "result": text,
             "session_id": session, "permission_denials": [], "total_cost_usd": 0])
    }
    switch mode {
    case "commit-crash":
        try? "work\n".write(toFile: cwd + "/work.txt", atomically: true, encoding: .utf8)
        shell(["git", "add", "work.txt"], cwd: cwd)
        shell(["git", "commit", "-q", "-m", "fixture work"], cwd: cwd)
        try? "outside\n".write(toFile: home() + "/outside.txt", atomically: true, encoding: .utf8)
        try? "half\n".write(toFile: cwd + "/half.txt", atomically: true, encoding: .utf8)
        exit(3)
    case "limit":
        // Resets in seconds, so later checks on this account are not held.
        say(["type": "rate_limit_event", "rate_limit_info": ["status": "rejected", "rateLimitType": "five_hour", "resetsAt": Date().timeIntervalSince1970 + 3]])
        result(true, "Claude usage limit reached. Your limit will reset at 5pm")
    case "hang":
        while !FileManager.default.fileExists(atPath: home() + "/release") { usleep(100_000) }
        result(false, "released")
    case "whoami":
        let socket = Wire.socket(try! ScopeMachine.load(home: URL(filePath: home()), hostname: "").settings)
        var record: [String: Any] = [:]
        if let client = try? WireClient(socket: socket) {
            record["ping"] = (try? client.call("ping"))?["principal"] ?? NSNull()
            do { _ = try client.call("job.submit", ["scope": "site", "prompt": "escalate myself"]); record["submit"] = "admitted" }
            catch { record["submit"] = "\(error)" }
        }
        try? jsonText(record).write(toFile: home() + "/whoami.json", atomically: true, encoding: .utf8)
        result(false, "done")
    case "mismatch":
        sleep(30)
    default:
        say(["type": "rate_limit_event", "rate_limit_info": ["status": "allowed", "rateLimitType": "five_hour", "utilization": 0.2,
                                                              "resetsAt": Date().timeIntervalSince1970 + 3600]])
        result(false, "done")
    }
    exit(0)
}

func fakeCodex() -> Never {
    var thread = ""
    var pendingApproval = false
    while let line = readLine() {
        let message = jsonObject(line)
        let id = message["id"]
        let params = message["params"] as? [String: Any] ?? [:]
        if message["method"] == nil, let id = id as? Int, id == 900 {
            let decision = (message["result"] as? [String: Any])?["decision"] as? String
            say(["method": "turn/completed", "params": ["threadId": thread, "turn": ["id": "t1", "status": decision == "accept" ? "completed" : "failed",
                                                                                     "error": decision == "accept" ? NSNull() as Any : ["message": "declined"] as Any]]])
            pendingApproval = false
            continue
        }
        guard let method = message["method"] as? String, let id else { continue }
        switch method {
        case "initialize": say(["id": id, "result": ["userAgent": "fixture"]])
        case "account/read":
            say(["id": id, "result": ["account": ["type": ProcessInfo.processInfo.environment["FAKE_CODEX_ACCOUNT"] ?? "chatgpt", "email": "fixture", "planType": "plus"],
                                      "requiresOpenaiAuth": true]])
        case "thread/start", "thread/resume":
            thread = params["threadId"] as? String ?? UUID().uuidString.lowercased()
            let path = home() + "/.codex/sessions/\(thread).jsonl"
            try? FileManager.default.createDirectory(atPath: home() + "/.codex/sessions", withIntermediateDirectories: true)
            try? Data("{\"fixture\":true}\n".utf8).write(to: URL(filePath: path))
            say(["id": id, "result": ["thread": ["id": thread, "path": path, "cliVersion": "fixture"], "model": "fixture"]])
        case "turn/start":
            say(["id": id, "result": ["turn": ["id": "t1"]]])
            let text = ((params["input"] as? [[String: Any]])?.first?["text"] as? String) ?? ""
            switch plan(text) {
            case "approve":
                pendingApproval = true
                say(["id": 900, "method": "item/commandExecution/requestApproval",
                     "params": ["threadId": thread, "turnId": "t1", "itemId": "i1", "command": "make deploy", "cwd": "/", "reason": "fixture"]])
            case "limit":
                say(["method": "turn/completed", "params": ["threadId": thread, "turn": ["id": "t1", "status": "failed",
                                                                                         "error": ["message": "usage limit", "codexErrorInfo": "usageLimitExceeded"]]]])
            default:
                say(["method": "account/rateLimits/updated", "params": ["rateLimits": ["primary": ["usedPercent": 30, "windowDurationMins": 300]]]])
                say(["method": "turn/completed", "params": ["threadId": thread, "turn": ["id": "t1", "status": "completed"]]])
            }
        case "account/rateLimits/read":
            say(["id": id, "result": ["rateLimits": ["primary": ["usedPercent": 30, "windowDurationMins": 300, "resetsAt": Int(Date().timeIntervalSince1970) + 3600],
                                                     "secondary": ["usedPercent": 10, "windowDurationMins": 10080]]]])
        default: say(["id": id, "error": ["code": -32601, "message": "fixture"]])
        }
    }
    _ = pendingApproval
    exit(0)
}

// MARK: Engine checks

/// Linux has no CryptoKit. The digest it uses instead is checked against published vectors, and against CryptoKit on the Mac.
func digestChecks() throws {
    for (text, expected) in [("", "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"),
                             ("abc", "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"),
                             ("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq", "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1"),
                             (String(repeating: "a", count: 1_000_000), "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0")] {
        try require(Platform.digest(Data(text.utf8)) == expected, "SHA-256 of \(text.count) bytes")
    }
    for count in 0..<200 {
        let data = Data((0..<count).map { _ in UInt8.random(in: 0...255) })
        try require(Platform.digest(data) == Platform.sha256(data), "SHA-256 of \(count) random bytes")
    }
}

func pickerChecks() throws {
    let scopes = ["site", "ops", "lab"].map { Picker.Scope(path: "/s/\($0)", name: $0, context: $0 == "lab" ? "beta" : "alpha", branch: "main") }
    let sessions: [[String: Any]] = [
        ["id": "ses-1", "state": "live", "scope": "/s/site", "account": "claude-a", "agent": "claude", "started_at": 400.0, "waiting": true],
        ["id": "ses-4", "state": "live", "scope": "/s/site", "host": "me@box", "agent": "ssh", "started_at": 450.0],
        ["id": "ses-2", "state": "ended", "scope": "/s/ops", "account": "codex-a", "agent": "codex", "started_at": 300.0],
        ["id": "ses-3", "state": "ended", "scope": "/s/ops", "account": NSNull(), "agent": "shell", "started_at": 200.0]]
    func keys(_ directory: String) -> [String] { Picker.scopes(scopes, sessions: sessions, directory: directory).map(\.path) }
    try require(keys("/") == ["/s/site", "/s/ops", "/s/lab"], "open scopes, then recent ones")
    try require(keys("/s/lab/deep") == ["/s/lab", "/s/site", "/s/ops"] && keys("/s/labs").first == "/s/site", "the scope you are in comes first")
    let accounts: [[String: Any]] = [["id": "claude-a", "vendor": "claude"], ["id": "codex-a", "vendor": "codex"]]
    let limits: [[String: Any]] = [["account": "claude-a", "window": "five-hour", "used": 23.4, "state": "available", "stale": false],
                                   ["account": "codex-a", "window": "weekly", "used": 90.0, "state": "available", "stale": true]]
    func tabs(_ scope: String) -> [Picker.Choice] {
        Picker.tabs(accounts: accounts, identities: ["claude-a": "a@example.invalid · max"], limits: limits, hosts: ["vps", "me@box"], sessions: sessions, scope: scope)
    }
    try require(tabs("/s/ops").map(\.key) == ["account:codex-a", "account:claude-a", "shell", "ssh:me@box", "ssh:vps", "ssh:"], "the last one used comes first")
    try require(tabs("/s/site").first?.key == "ssh:me@box" && tabs("/s/lab").first?.key == "account:claude-a", "per scope")
    try require(tabs("/s/ops").prefix(2).map { [$0.name, $0.detail, $0.limits.map { "\($0.window) \($0.used ?? -1)" }.joined()] } == [["codex-a", "sign-in unknown", ""], ["claude-a", "a@example.invalid · max", "five-hour 23"]],
                "account row, without stale limits")
    try require(Picker.tabs(accounts: [["id": "main", "vendor": "codex"]], identities: [:], limits: [], hosts: [], sessions: [], scope: "/").first?.name == "main (codex)", "an account always says its vendor")
    try require(["box", "me@box", "10.0.0.2", "fe80::1%en0"].allSatisfy(Picker.host) && !["", "-oProxyCommand=x", "a b", "$(x)", "box;x", "box\n-x"].contains(where: Picker.host), "SSH destinations")
    let config = Picker.ssh(config: "Include conf.d/*\nHost box alias\n  HostName 10.0.0.2\nhost=\"vps\"\nHost *.lan !bad -x\nMatch all\n")
    try require(config.hosts == ["box", "alias", "vps"] && config.includes == ["conf.d/*"], "SSH config hosts")
}

/// A chosen row's words, without its icons.
func bare(_ text: String) -> String {
    String(String.UnicodeScalarView(text.unicodeScalars.filter { !(0xE000...0xF8FF).contains($0.value) && $0.value < 0xF0000 })).trimmingCharacters(in: .whitespaces)
}

/// Where the keys go: the row behind the bar, or the machine in the strip.
func chosenRows(_ home: Home) -> [String] {
    home.draw(width: 120, height: 24).flatMap { line -> [String] in
        let machine = line.components(separatedBy: "\u{1b}[1;7;34m").dropFirst().map { $0.components(separatedBy: "\u{1b}")[0] }
        let text = line.replacingOccurrences(of: "\u{1b}\\[[0-9;]*m", with: "", options: .regularExpression)
        return machine + text.components(separatedBy: "▌").dropFirst().map { $0.components(separatedBy: "│")[0] }
    }.map(bare)
}

/// The wait for another machine, Contexts, and a new scope in a folder the owner picks.
func homeManageChecks() throws {
    func plain(_ lines: [String]) -> [String] { lines.map { $0.replacingOccurrences(of: "\u{1b}\\[[0-9;]*m", with: "", options: .regularExpression) } }
    var state = Home.State()
    state.scopes = [Picker.Scope(path: "/s/site", name: "site", context: "alpha", branch: "main"), Picker.Scope(path: "/s/lab", name: "lab", context: "beta", branch: "dev")]
    state.contexts = ["alpha": ["/s/site"], "beta": ["/s/lab"], "gamma": []]
    state.accounts = ["alpha": [["id": "claude-a", "vendor": "claude"]]]
    state.identities = ["alpha/claude-a": "me@example.invalid"]
    var home = Home(machines: ["mac", "box"], directory: "/")
    home.folders = { ["/": ["srv", "Users"], "/srv": ["site", "work"]][$0] ?? [] }
    home.update(state)
    func type(_ keys: String) -> Home.Action? { Home.keys(keys).map { home.press($0) }.last ?? nil }
    func screen() -> String { plain(home.draw(width: 120, height: 24)).joined(separator: "\n") }
    func chosen() -> String { chosenRows(home).first ?? "" }
    func fills(_ what: String) throws {
        for (width, height) in [(120, 24), (60, 10), (24, 6)] {
            try require(plain(home.draw(width: width, height: height)).allSatisfy { $0.count == width }, "\(what) fills \(width) by \(height)")
        }
    }

    // While SSH connects to another machine, the screen stays and says so.
    try require(type("kl\r") == .machine("box"), "Enter opens box")
    home.connect("box")
    try require(screen().contains("Connecting to box") && screen().contains("ctrl-c cancels") && !screen().contains("site"), "waiting for box:\n\(screen())")
    try require(plain(home.draw(width: 40, height: 10)).joined().contains("Connecting to box"), "waiting for box, narrow")
    // A broken connection says what happened, and any key but Enter ends the waiting.
    home.lose("box", again: Date(timeIntervalSinceNow: 7.5))
    try require(chosen() == "box" && screen().contains("Lost the connection to box") && screen().contains("Trying again in 8 s"), "lost box:\n\(screen())")
    try require(type("\r") == .machine("box") && home.lost?.host == "box", "Enter tries at once")
    home.connect("box")
    try require(screen().contains("Connecting to box again"), "trying again:\n\(screen())")
    home.lose("box", again: nil)
    try require(screen().contains("Enter connects again.") && !screen().contains("Trying"), "a machine that may want Touch ID waits:\n\(screen())")
    try require(type("h") == nil && home.lost == nil && chosen() == "mac", "another key takes over")
    home.lose("box", again: nil)
    try require(type("\u{1b}") == nil && home.lost == nil && screen().contains("site"), "Esc goes back to this machine")
    home.connect("box")
    home.returned()
    try require(chosen() == "lab" && screen().contains("site"), "back from box on the scopes: \(chosen())")

    // Tab shows Contexts: their accounts, a way to add one, and their scopes.
    try require(type("\t") == nil && screen().contains("New") == false && screen().contains("0 scopes") && chosen().hasPrefix("alpha"), "contexts:\n\(screen())")
    try require(type("\r") == nil && screen().contains("me@example.invalid") && screen().contains("Claude account") && screen().contains("site"), "a Context:\n\(screen())")
    try fills("the Contexts view")
    try require(type("\r") == .login(context: "alpha", account: "claude-a"), "Enter signs an account in")
    try require(type("j\r") == nil && screen().contains("new claude account claude-alpha▏") && type("\r") == .addAccount(context: "alpha", vendor: "claude", id: "claude-alpha"), "a new account, named for its Context")
    try require(type("jj\r") == nil && screen().contains("Context for site:") && type("l\r") == .move(scope: "/s/site", context: "beta"), "a scope moves to another Context")
    try require(type("\r\r") == nil, "moving to its own Context does nothing")
    try require(type("hjjj\rBad\r") == nil && screen().contains("A Context ID is up to 32"), "a bad Context ID")
    try require(type("\u{7f}\u{7f}\u{7f}delta\r") == .createContext(id: "delta"), "a new Context")
    home.done(.createContext(id: "delta"))
    try require(screen().contains("Created Context delta"), "says what it made")

    // A new scope: any folder, folders made on the way, a name, then its Context.
    try require(type("\tjj") == nil && chosen() == "new scope" && screen().contains("Pick any folder on mac"), "new scope explains itself:\n\(screen())")
    try require(type("\r") == nil && screen().contains("New scope in /") && screen().contains("Users"), "folders from the top")
    try require(type("jjl") == nil && screen().contains("New scope in /srv") && screen().contains("work"), "into a folder")
    try require(type("h") == nil && chosen() == "srv", "back up, on the folder it came from")
    try fills("the folder picker")
    try require(type("l\u{1b}") == nil && !screen().contains("New scope in") && chosen() == "new scope", "Esc leaves the picker")
    try require(type("\rjjl") == nil && type("j\r.x\r") == nil && screen().contains("A folder name can't"), "a hidden folder name")
    try require(type("\u{7f}\u{7f}deep\r") == .makeFolder(path: "/srv/deep"), "a new folder")
    home.done(.makeFolder(path: "/srv/deep"))
    try require(screen().contains("New scope in /srv/deep"), "in the new folder")
    try require(type("\rSite\r") == nil && screen().contains("A scope name is up to 64"), "a bad scope name")
    try require(type("\u{7f}\u{7f}\u{7f}\u{7f}site\r") == nil && screen().contains("Context for site:") && type("l\r") == .createScope(path: "/srv/deep/site", context: "beta"), "a new scope and its Context")
    home.done(.createScope(path: "/srv/deep/site", context: "beta"))
    try require(screen().contains("Created site in beta") && !screen().contains("New scope in"), "back to the scopes")
}

func homeChecks() throws {
    func plain(_ lines: [String]) -> [String] { lines.map { $0.replacingOccurrences(of: "\u{1b}\\[[0-9;]*m", with: "", options: .regularExpression) } }
    func scope(_ name: String) -> Picker.Scope { Picker.Scope(path: "/s/\(name)", name: name, context: "alpha", branch: "main") }
    let now = Date().timeIntervalSince1970
    var state = Home.State()
    state.scopes = ["lab", "ops", "site"].map(scope)
    state.accounts = ["alpha": [["id": "claude-a", "vendor": "claude"], ["id": "codex-a", "vendor": "codex"]]]
    state.sessions = [["id": "ses-1", "state": "live", "scope": "/s/site", "account": "claude-a", "started_at": now - 7300, "waiting": true, "tmux": "site", "window": "@1"],
                      ["id": "ses-2", "state": "live", "scope": "/s/site", "account": "codex-a", "started_at": now - 300, "tmux": "site", "window": "@2"]]
    var home = Home(machines: ["mac", "box"], directory: "/")
    /// Presses keys and returns what the last one asked for.
    func type(_ keys: String) -> Home.Action? { Home.keys(keys).map { home.press($0) }.last ?? nil }
    func screen(_ width: Int = 110, _ height: Int = 20) -> String { plain(home.draw(width: width, height: height)).joined(separator: "\n") }
    func chosen() -> [String] { chosenRows(home) }

    try require(screen().contains("Reading…") && screen().contains("box"), "the machines, before halcyond answers")
    home.update(state)
    try require(screen().contains("●●") && screen().contains("● 1 waiting") && screen().contains("waiting for you") && screen().contains("\u{F0415}  \u{F06A9} claude-a"), "scopes and tabs show together: \n\(screen())")
    for (width, height) in [(110, 20), (84, 12), (60, 10), (24, 6), (10, 3), (300, 80)] {
        let lines = plain(home.draw(width: width, height: height))
        try require(lines.count == height && lines.allSatisfy { $0.count == width }, "every line fills \(width) by \(height)")
    }
    // It starts on the machines, unless there is only this one.
    try require(chosen() == ["mac"], "starts on the machines: \(chosen())")
    var single = Home(machines: ["mac"], directory: "/")
    single.update(state)
    try require(chosenRows(single).first?.hasPrefix("site") == true, "one machine starts on its scopes")
    // Another machine: only Enter connects. Nothing of this machine shows beside it.
    try require(type("\u{1b}[A\u{1b}[C") == nil && chosen() == ["box"] && screen().contains("Enter opens box") && !screen().contains("site"), "another machine")
    try require(type("\r") == .machine("box"), "Enter opens another machine")
    // Machine, scope, tab.
    try require(type("h\r") == nil && chosen().first?.hasPrefix("site ") == true, "the open scope first: \(chosen())")
    try require(type("\r") == nil && chosen().first?.contains("waiting for you") == true, "the waiting tab first")
    try require(type("\r") == .show(group: "site", window: "@1") && type("2") == .show(group: "site", window: "@2") && type("9") == nil, "tabs by Enter and by number")
    try require(type("n\r") == .open(scope: "/s/site", choice: "account:codex-a"), "n goes to what this scope used last")
    try require(type("w") == .show(group: "site", window: "@1"), "w goes to the tab that waits")
    // Closing asks first, and any other key keeps the tab.
    try require(type("x") == nil && screen().contains("Close claude-a?") && type("q") == nil && !screen().contains("Close claude-a?"), "closing asks")
    try require(type("xy") == .close(session: "ses-1"), "y closes")
    // Find narrows one column; what it found stays chosen.
    try require(type("\u{1b}/OP") == nil && !screen().contains(" lab ") && type("\r") == nil && screen().contains("│  ops ") && screen().contains("lab"), "find a scope")
    try require(type("/zzz") == nil && screen().contains("Nothing matches") && type("\u{1b}") == nil && screen().contains("shell"), "Esc clears find")
    // An SSH host is checked before anything uses it.
    try require(type("/another\r") == nil && type("-oProxyCommand=x\r") == nil && screen().contains("is not an SSH host"), "an option is not a host")
    try require(type("/another\r") == nil && type("me@bok\u{7f}x\r") == .open(scope: "/s/ops", choice: "ssh:me@box"), "a typed host")
    // Rows keep their place while the owner is choosing.
    state.sessions.append(["id": "ses-3", "state": "live", "scope": "/s/lab", "account": "codex-a", "started_at": now, "tmux": "lab", "window": "@3"])
    home.update(state)
    let names = plain(home.draw(width: 110, height: 20)).compactMap { line in ["site", "lab", "ops"].first { line.contains("\u{F024B} \($0) ") } }
    try require(names == ["site", "lab", "ops"] && chosen().count == 1, "scopes keep their order: \(names)")
    // While halcyond is away the list stays, and says so. Without a list, the other machines are still there.
    var down = Home.State()
    down.problem = "halcyond is not running"
    home.update(down)
    try require(screen().hasSuffix(" halcyond is not running".padding(toLength: 110, withPad: " ", startingAt: 0)) && screen().contains("●●"), "a gap keeps the list")
    var absent = Home(machines: ["mac", "box"], directory: "/")
    absent.update(down)
    let missing = plain(absent.draw(width: 110, height: 20)).joined(separator: "\n")
    try require(missing.contains("halcyond is not ") && missing.contains("\u{F048B} box "), "another machine is still there")
    // Names from folders and branches cannot command the terminal.
    state.scopes = [Picker.Scope(path: "/s/x", name: "a\u{1b}[2Jb\u{202e}", context: "alpha", branch: "c\u{7}")]
    home.update(state)
    try require(!home.draw(width: 110, height: 20).joined().contains("\u{1b}[2J") && !screen().contains("\u{7}") && !screen().contains("\u{202e}"), "names are only text")
    try require(type("q") == .quit && type("\u{3}") == .quit, "leaving")
    // The popup over a tab offers only new tabs in its scope.
    state.scopes = [scope("site")]
    home = Home(machines: ["mac", "box"], directory: "/", scope: "/s/site", only: true)
    home.update(state)
    try require(!screen().contains("waiting") && !screen().contains("box") && type("\r") == .open(scope: "/s/site", choice: "account:codex-a") && type("\u{1b}") == .quit, "new tab popup")
    // A scope's deltas, by status, in the same place as its tabs or in their own popup.
    let deltas = [Delta(file: "deltas/2026-05-01T00-00-00Z-e.md", title: "Echo", status: "proposed"), Delta(file: "deltas/2026-02-01T00-00-00Z-b.md", title: "Bravo", status: "applied"),
                  Delta(file: "deltas/a.md", title: "Alpha", status: "applied"), Delta(file: "deltas/d.md", title: "Delta", status: nil, said: "Approved by me"), Delta(file: "deltas/n.md", title: "None", status: nil)]
    home = Home(machines: ["mac"], directory: "/", scope: "/s/site")
    home.inventory = { $0 == "/s/site" ? deltas : [] }
    home.update(state)
    try require(type("e") == nil && ["site · deltas", "Proposed · 1", "Applied · 2", "Not standard · 1", "Approved by me", "No status · 1", "2026-05-01"].allSatisfy(screen(110, 30).contains), "deltas by status:\n\(screen(110, 30))")
    try require(type("/applied") == nil && screen().contains("Applied · 2") && !screen().contains("Echo"), "find by status")
    try require(type("\r") == .open(scope: "/s/site", choice: "delta:deltas/2026-02-01T00-00-00Z-b.md") && !screen().contains("Bravo"), "Enter opens a delta")
    try require(type("e") == nil && type("\u{1b}") == nil && screen().contains("claude-a") && !screen().contains("Echo"), "Esc goes back to the tabs")
    try require(type("en") == nil && !screen().contains("Echo") && type("\r") == .open(scope: "/s/site", choice: "account:codex-a"), "n leaves the deltas")
    home.inventory = { _ in [] }
    try require(type("e") == nil && screen().contains("no deltas yet") && screen().contains("claude-a"), "a scope without deltas")
    // On another machine the same strip leads back, or straight on to a third.
    home = Home(machines: ["mac", "box", "pi"], own: 1, directory: "/")
    home.update(state)
    try require(chosen().first?.hasPrefix("site") == true && type("\u{1b}") == nil && chosen() == ["box"] && screen().contains("back to mac"), "Esc goes up to the machines: \(chosen())")
    try require(type("\u{1b}") == .machine("mac") && type("h\r") == .machine("mac") && type("ll\r") == .machine("pi"), "back to the first machine, or on to another")
    try require(type("h") == nil && type("j") == nil && chosen().first?.hasPrefix("site") == true && type("q") == .quit, "down into this machine again")
    // Limits show as bars.
    state.limits = [["context": "alpha", "account": "claude-a", "stale": false, "window": "five-hour", "used": 50], ["context": "alpha", "account": "codex-a", "stale": false, "window": "weekly", "state": "exhausted"]]
    home.update(state)
    try require(screen().contains("5h ━━━━━━━━  50%") && screen().contains("week limit reached"), "limits:\n\(screen())")
    try require(Home.keys("\u{1b}[13;2u\u{1b}OA\u{1b}é\r") == [.up, .escape, .text("é"), .enter], "terminal keys")
}

func engineChecks(_ root: URL) throws {
    // Cron and its zone.
    let quarter = try Cron("*/15 * * * *", zone: "UTC")
    let base = ISO8601DateFormatter().date(from: "2026-12-20T10:07:00Z")!
    try require(quarter.next(after: base) == ISO8601DateFormatter().date(from: "2026-12-20T10:15:00Z"), "every 15 minutes")
    let weekday = try Cron("0 9 * * 1-5", zone: "America/New_York")
    try require(weekday.next(after: base) == ISO8601DateFormatter().date(from: "2026-12-21T14:00:00Z"), "09:00 New York on Monday")
    try fails("a bad cron") { _ = try Cron("61 * * * *", zone: "UTC") }
    try fails("an unknown zone") { _ = try Cron("* * * * *", zone: "Mars/Base") }

    // Admission against the reserve, staleness and limit states.
    let now = 1_000_000.0
    func window(_ used: Double?, _ state: String = "available", age: Double = 0, reset: Double? = nil) -> [Window] {
        [Window(account: "a", name: "five-hour", used: used, resetsAt: reset, observedAt: now - age, source: "test", state: state)]
    }
    let reserve = Defaults.reserve
    try require(Capacity.admit(windows: window(65), holds: 0, sinceStale: 0, reserve: reserve, interactiveSince: nil, now: now).admit, "65% + estimate fits 70%")
    try require(!Capacity.admit(windows: window(66), holds: 0, sinceStale: 0, reserve: reserve, interactiveSince: nil, now: now).admit, "66% + estimate passes 70%")
    try require(!Capacity.admit(windows: window(60), holds: 2, sinceStale: 0, reserve: reserve, interactiveSince: nil, now: now).admit, "local holds count")
    try require(Capacity.admit(windows: window(10, age: 700), holds: 0, sinceStale: 0, reserve: reserve, interactiveSince: nil, now: now).admit, "stale: one probe")
    try require(!Capacity.admit(windows: window(10, age: 700), holds: 0, sinceStale: 1, reserve: reserve, interactiveSince: nil, now: now).admit, "stale: only one probe")
    try require(!Capacity.admit(windows: window(10, age: 5), holds: 0, sinceStale: 1, reserve: reserve, interactiveSince: now, now: now).admit, "interactive session makes it stale")
    let full = Capacity.admit(windows: window(100, "exhausted", reset: now + 600), holds: 0, sinceStale: 0, reserve: reserve, interactiveSince: nil, now: now)
    try require(!full.admit && full.until == now + 600, "exhausted until the reset")
    try require(!Capacity.admit(windows: window(10, "warning"), holds: 0, sinceStale: 0, reserve: reserve, interactiveSince: nil, now: now).admit, "warning parks")

    // Policy overrides.
    let policy = Policy().applying(["claudeMode": "acceptEdits", "routes": ["git"]])
    try require(policy.claudeMode == "acceptEdits" && policy.routes == ["git"] && policy.approvalRoute == "owner", "overrides merge")
    try fails("an unknown policy field") { try Policy.validate(["mode": "x"]) }
    try fails("a bad Claude mode") { try Policy.validate(["claudeMode": "yolo"]) }

    // Adapters.
    let started = ClaudeStream.events(["type": "system", "subtype": "init", "session_id": "s", "apiKeySource": "none"])
    try require(started.first?["type"] as? String == "started" && started.first?["reported"] as? String == "none", "Claude init")
    let limited = ClaudeStream.events(["type": "result", "is_error": true, "result": "Claude usage limit reached", "session_id": "s"])
    try require(limited.first?["limited"] as? Bool == true, "Claude limit result")
    let unified = ClaudeStream.events(["type": "rate_limit_event", "rate_limit_info": ["status": "allowed", "rateLimitType": "five_hour", "unifiedWindows": [
        "five_hour": ["status": "allowed", "utilization": 0.49, "resetsAt": 1], "seven_day": ["status": "allowed_warning", "utilization": 0.13]]]])
    let claudeWindows = unified.first?["windows"] as? [[String: Any]] ?? []
    try require(claudeWindows.count == 2 && claudeWindows[0]["window"] as? String == "five-hour" && claudeWindows[0]["used"] as? Double == 49
                && claudeWindows[1]["window"] as? String == "weekly" && claudeWindows[1]["state"] as? String == "warning", "Claude unified windows")
    let windows = CodexWire.limits(["primary": ["usedPercent": 40, "windowDurationMins": 300], "secondary": ["usedPercent": 100, "windowDurationMins": 10080]])
    try require(windows.count == 2 && windows[0]["window"] as? String == "five-hour" && windows[1]["state"] as? String == "exhausted", "Codex windows")
    try require(Account(id: "c", vendor: "claude", kind: "subscription", home: nil, background: true).matches(reported: "ANTHROPIC_API_KEY") == false, "mismatch detected")

    // The engine.
    var clock = now
    let ledger = try Ledger(path: root.appending(path: "engine.sqlite"))
    // A ledger from before SSH tabs gains the host column when it's opened.
    try ledger.exec("ALTER TABLE sessions DROP COLUMN host")
    try require(try Ledger(path: ledger.path).rows("SELECT host FROM sessions").isEmpty, "older ledger")
    let engine = try Engine(ledger: ledger, context: "alpha", machine: "m1", clock: { clock })
    let claude = Account(id: "claude-a", vendor: "claude", kind: "subscription", home: nil, background: true)
    let codex = Account(id: "codex-a", vendor: "codex", kind: "subscription", home: nil, background: true)
    let (r1, job) = try engine.submit(scope: "/s/site", agents: ["claude", "codex"], environment: .worktree, instruction: "do it",
                                      reason: "test", origin: "test", idempotency: "k1", by: .owner)
    let (r2, same) = try engine.submit(scope: "/s/site", agents: ["claude"], environment: .worktree, instruction: "do it",
                                       reason: "test", origin: "test", idempotency: "k1", by: .owner)
    try require(r1 == .admitted && r2 == .superseded && same == job, "idempotent submit")
    var launches = try engine.admit(accounts: [claude, codex], reserve: reserve, survivors: [])
    try require(launches.count == 1 && launches[0].account == "claude-a", "first account admitted")
    try require(try engine.admit(accounts: [claude, codex], reserve: reserve, survivors: []).isEmpty, "one live attempt per job")
    try engine.finish(launches[0].attempt, .failed, error: "boom")
    try require(try engine.job(job)?["state"]?.text == "queued", "work failure retries")
    // Three more work failures exhaust the budget and escalate.
    for _ in 0..<3 {
        launches = try engine.admit(accounts: [claude, codex], reserve: reserve, survivors: [])
        try engine.finish(launches[0].attempt, .failed, error: "boom")
    }
    try require(try engine.job(job)?["state"]?.text == "waiting", "work budget exhausted")
    let escalation = try ledger.row("SELECT * FROM escalations WHERE job=?", [.text(job)])
    try require(escalation?["kind"]?.text == "work-retries-exhausted", "escalated")
    _ = try engine.answer(escalation?["id"]?.text ?? "", "retry", text: nil, by: .owner)
    launches = try engine.admit(accounts: [claude, codex], reserve: reserve, survivors: [])
    try require(launches.first?.resume == nil || launches.first?.account == "claude-a", "retry after the answer")
    // A switch moves to another account at once; the full window blocks its account.
    _ = try engine.observe(account: "claude-a", windows: [["window": "five-hour", "state": "exhausted", "resetsAt": clock + 3600]], source: "test")
    try engine.finish(launches[0].attempt, .switched, error: "limit")
    launches = try engine.admit(accounts: [claude, codex], reserve: reserve, survivors: [])
    try require(launches.first?.account == "codex-a" && launches.first?.resume == nil && launches.first?.previous != nil, "switched to codex with a continuation")
    // Infrastructure failures back off.
    try engine.finish(launches[0].attempt, .lost, error: "gone", uncertain: true)
    try require(try engine.job(job)?["state"]?.text == "blocked", "infrastructure backoff")
    try require(try engine.admit(accounts: [claude, codex], reserve: reserve, survivors: []).isEmpty, "not before the backoff")
    // The switch spent one infrastructure retry, so this is the second: 60 s.
    clock += 61
    launches = try engine.admit(accounts: [claude, codex], reserve: reserve, survivors: [])
    try require(launches.first?.account == "codex-a", "after the backoff, still not the exhausted account")
    // Cancel ends the live attempt through halcyond.
    let (cancelled, live) = try engine.cancel(job, by: .owner)
    try require(cancelled == .verified && live == launches[0].attempt && (try engine.job(job)?["state"]?.text) == "cancelling", "cancelling")
    try engine.finish(launches[0].attempt, .cancelled)
    try require(try engine.job(job)?["state"]?.text == "cancelled", "cancelled")

    // Host environments need claims; a checkout is one attempt at a time per scope.
    try fails("host work without a claim") {
        _ = try engine.submit(scope: "/s/ops", agents: ["claude"], environment: .host, instruction: "x", reason: "", origin: "", idempotency: nil, by: .owner)
    }
    _ = try engine.observe(account: "claude-a", windows: [["window": "five-hour", "used": 10, "state": "available"]], source: "test")
    let (_, c1) = try engine.submit(scope: "/s/ops", agents: ["claude"], environment: .checkout, instruction: "x", reason: "", origin: "", idempotency: nil, by: .owner)
    let (_, c2) = try engine.submit(scope: "/s/ops", agents: ["claude"], environment: .checkout, instruction: "y", reason: "", origin: "", idempotency: nil, by: .owner)
    launches = try engine.admit(accounts: [claude], reserve: reserve, survivors: [])
    try require(launches.map(\.job) == [c1], "the checkout admits one job")
    try require((try engine.job(c2)?["outcome"]?.text ?? "").contains("checkout is held"), "the second waits on the checkout")
    try engine.finish(launches[0].attempt, .lost, error: "gone", uncertain: true, survivor: 99999)
    clock += 60
    try require(try engine.admit(accounts: [claude], reserve: reserve, survivors: [launches[0].attempt]).isEmpty, "a surviving process holds the checkout")
    // Edits check the revision; pause stops admission only.
    let revision = try engine.job(c2)?["revision"]?.int ?? 0
    try require(try engine.edit(c2, expected: revision + 5, changes: ["instruction": "z"], by: .owner).0 == .stale, "stale edit refused")
    try require(try engine.edit(c2, expected: revision, changes: ["instruction": "z"], by: .owner).0 == .verified, "current edit applied")
    try require(try engine.pause(c2, true, by: .owner) == .verified && (try engine.job(c2)?["state"]?.text) == "paused", "paused")

    // Delegations.
    let delegation = try engine.issue(holder: "agent:bot", ops: ["observe", "submit"], scopes: ["site"], expires: clock + 3600, keyHash: "h", by: .owner)
    let bot = Principal(id: "agent:bot", method: .key, delegation: delegation, revision: 1, attempt: nil)
    try require(try engine.authorize(bot, .submit, scope: "site") == nil, "delegated submit")
    try require(try engine.authorize(bot, .cancel, scope: "site") != nil, "operation outside the delegation")
    try require(try engine.authorize(bot, .submit, scope: "ops") != nil, "scope outside the delegation")
    // A worktree inside its repository's folder is covered by the repository's name, as `scope list` shows it.
    let site = FileManager.default.temporaryDirectory.appending(path: "halcyon-operations-\(UUID().uuidString)/site", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: site.deletingLastPathComponent()) }
    for path in [".git", "main"] { try FileManager.default.createDirectory(at: site.appending(path: path), withIntermediateDirectories: true) }
    try Data("gitdir: ../.git/worktrees/main\n".utf8).write(to: site.appending(path: "main/.git"))
    try require(try engine.authorize(bot, .submit, scope: site.appending(path: "main").path) == nil, "a nested worktree goes by its repository's name")
    try require(try engine.authorize(bot, .delegate, scope: nil) != nil, "never delegated")
    try fails("an agent issues a delegation") { _ = try engine.issue(holder: "agent:x", ops: ["observe"], scopes: ["*"], expires: nil, keyHash: nil, by: bot) }
    // A responsibility acts on its creator's delegation, checked again at each trigger.
    let responsibility = try engine.responsibility(scope: "/s/site", trigger: "*/5 * * * *", zone: "UTC", instruction: "tend", agents: ["claude"],
                                                   environment: .worktree, overlap: "skip", catchup: 0, jitter: 0, claims: [], overrides: [:], by: bot)
    clock += 301
    let fired = try engine.fireDue()
    try require(fired.count == 1, "a scheduled fire")
    try require(try engine.fireDue().isEmpty, "a fire happens once")
    clock += 300
    try require(try engine.fireDue().isEmpty, "overlap skip while the first is unfinished")
    try require(try ledger.row("SELECT count(*) AS n FROM fires WHERE responsibility=? AND outcome LIKE 'skipped%'", [.text(responsibility)])?["n"]?.int == 1, "skip recorded")
    try engine.revoke(delegation, by: .owner)
    clock += 300
    _ = try engine.fireDue()
    try require(try ledger.row("SELECT count(*) AS n FROM escalations WHERE kind='delegation-blocked'")?["n"]?.int == 1, "a revoked delegation blocks the trigger")
    clock += 2 * 3600
    _ = try engine.fireDue()
    try require(try ledger.row("SELECT count(*) AS n FROM fires WHERE responsibility=? AND outcome LIKE 'missed%'", [.text(responsibility)])?["n"]?.int ?? 0 > 0,
                "fires past the catch-up window are recorded as missed")

    // Approvals expire to the policy's answer.
    let approval = try engine.escalate(job: c2, attempt: nil, session: nil, kind: "approval", detail: [:], scope: "/s/ops", expires: clock + 10)
    clock += 11
    let expired = try engine.expire()
    try require(expired.first?["id"]?.text == approval && (try ledger.row("SELECT answer FROM escalations WHERE id=?", [.text(approval)])?["answer"]?.text) == "decline",
                "expired approval declined")

    // A restore raises the generation and loses live attempts; another machine's ledger is history only.
    let generation = engine.generation
    try engine.restored(sameMachine: true)
    try require(engine.generation == generation + 1, "generation raised")
    let other = try Engine(ledger: try Ledger(path: root.appending(path: "engine.sqlite")), context: "alpha", machine: "m2")
    try require(other.readOnly, "another machine's ledger is read-only")
    try require(try other.submit(scope: "/s/site", agents: ["claude"], environment: .worktree, instruction: "x", reason: "", origin: "", idempotency: nil, by: .owner).0 == .denied,
                "no work from history")
}

// MARK: The daemon

final class Fixture {
    let root: URL
    let home: URL
    let tmux: String
    var daemon: Process?
    let halcyond: String
    private var settings: URL?

    init() throws {
        // Short: a Unix socket path holds at most 103 bytes.
        root = URL(filePath: "\(temporary)/hops-\(UUID().uuidString.prefix(8).lowercased())", directoryHint: .isDirectory)
        home = root.appending(path: "home", directoryHint: .isDirectory)
        tmux = "halcyon-check-\(getpid())"
        halcyond = URL(filePath: CommandLine.arguments[0]).deletingLastPathComponent().appending(path: "halcyond").path
        try FileManager.default.createDirectory(at: home.appending(path: ".local/bin"), withIntermediateDirectories: true)
        let me = URL(filePath: CommandLine.arguments[0]).standardizedFileURL.path
        for (name, mode) in [("claude", "fake-claude"), ("codex", "fake-codex")] {
            let file = home.appending(path: ".local/bin/\(name)")
            try "#!/bin/sh\nexec '\(me)' \(mode) \"$@\"\n".write(to: file, atomically: true, encoding: .utf8)
            chmod(file.path, 0o755)
        }
        // Never the real ssh: it reads the owner's own config whatever HOME says. Fails to connect once, then ends as a remote shell would.
        let ssh = home.appending(path: ".local/bin/ssh")
        try "#!/bin/sh\n[ -e \"$HOME/linked\" ] && exit 1\ntouch \"$HOME/linked\"\necho 'ssh: no route' >&2\nexit 255\n".write(to: ssh, atomically: true, encoding: .utf8)
        chmod(ssh.path, 0o755)
        try "[user]\n\tname = Fixture\n\temail = fixture@example.invalid\n[init]\n\tdefaultBranch = main\n".write(to: home.appending(path: ".gitconfig"), atomically: true, encoding: .utf8)
        setenv("HOME", home.path, 1)
        setenv("HALCYON_TMUX", tmux, 1)
        setenv("HALCYON_ACTIVITY", "off", 1)
        setenv("GIT_CONFIG_NOSYSTEM", "1", 1)
        unsetenv("GIT_CONFIG_GLOBAL")
        // The root is /srv/halcyon on Linux, where the owner creates it. The tests stay in their own home.
        try FileManager.default.createDirectory(at: home.appending(path: "halcyon"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: machine.settings, withIntermediateDirectories: true)
        try configure("")
        unsetenv("TMUX")
    }

    func configure(_ more: String) throws {
        let file = settings ?? machine.settings.appending(path: "machine.json")
        settings = file
        try "{\"version\": 1, \"root\": \"~/halcyon\"\(more)}".write(to: file, atomically: true, encoding: .utf8)
    }

    var machine: ScopeMachine { try! ScopeMachine.load(home: home, hostname: ScopeMachine.localHostname) }
    var socket: URL { Wire.socket(machine.settings) }

    func start() throws {
        let task = Process()
        task.executableURL = URL(filePath: halcyond)
        task.arguments = ["serve"]
        task.standardOutput = FileHandle.nullDevice
        let log = root.appending(path: "halcyond.log")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        let handle = try FileHandle(forWritingTo: log)
        handle.seekToEndOfFile()
        task.standardError = handle
        try task.run()
        daemon = task
        try wait("halcyond to listen") { (try? WireClient(socket: socket, timeout: 2)) != nil }
    }

    func kill() {
        guard let daemon else { return }
        destroy(daemon.processIdentifier)
        daemon.waitUntilExit()
        self.daemon = nil
    }

    func call(_ method: String, _ params: [String: Any] = [:]) throws -> [String: Any] {
        try WireClient(socket: socket).call(method, params)
    }

    func job(_ id: String) throws -> [String: Any] { try call("job.show", ["job": id]) }
    func state(_ id: String) throws -> String { (try job(id)["job"] as? [String: Any])?["state"] as? String ?? "" }
    func attempts(_ id: String) throws -> [[String: Any]] { try job(id)["attempts"] as? [[String: Any]] ?? [] }

    func cleanup() {
        kill()
        // Runners and fixture agents left by a failed check all name this fixture's folder.
        let stop = Process()
        stop.executableURL = URL(filePath: "/usr/bin/pkill")
        stop.arguments = ["-KILL", "-f", root.path]
        try? stop.run()
        stop.waitUntilExit()
        FileManager.default.createFile(atPath: home.path + "/release", contents: nil)
        let task = Process()
        task.executableURL = URL(filePath: "/usr/bin/env")
        task.arguments = ["tmux", "-L", tmux, "kill-server"]
        task.standardError = FileHandle.nullDevice
        try? task.run()
        task.waitUntilExit()
        if ProcessInfo.processInfo.environment["HALCYON_KEEP"] == nil { try? FileManager.default.removeItem(at: root) }
        else { FileHandle.standardError.write(Data("kept \(root.path)\n".utf8)) }
    }
}

let git: GitRunner = { arguments, directory in
    let task = Process()
    task.executableURL = URL(filePath: "/usr/bin/env")
    task.arguments = ["git"] + arguments
    task.currentDirectoryURL = directory
    let output = Pipe()
    task.standardOutput = output
    task.standardError = FileHandle.nullDevice
    try task.run()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    task.waitUntilExit()
    guard task.terminationStatus == 0 else { throw Failure(description: "git \(arguments.joined(separator: " ")) failed") }
    return String(decoding: data, as: UTF8.self)
}

func output(_ arguments: [String]) throws -> String {
    let task = Process(), pipe = Pipe()
    task.executableURL = URL(filePath: "/usr/bin/env")
    task.arguments = arguments
    task.standardOutput = pipe
    try task.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    task.waitUntilExit()
    guard task.terminationStatus == 0 else { throw Failure(description: "\(arguments.first ?? "") failed") }
    return String(decoding: data, as: UTF8.self)
}

func daemonChecks(_ f: Fixture) throws {
    let conf = try output(["HOME=\(f.root.path)/new", f.halcyond, "tmux-conf"]).trimmingCharacters(in: .newlines)
    try require(FileManager.default.fileExists(atPath: conf), "an install writes the tmux settings on a new machine")
    let machine = f.machine
    try ScopeRegistry.create("alpha", machine)
    try ScopeRegistry.create("beta", machine)
    let site = try ScopeCreation.create(slug: "site", context: "alpha", remote: nil, machine: machine, now: Date(), git: git)
    let ops = try ScopeCreation.create(slug: "ops", context: "alpha", remote: nil, machine: machine, now: Date(), git: git)
    _ = try ScopeCreation.create(slug: "lab", context: "beta", remote: nil, machine: machine, now: Date(), git: git)
    try ScopeRegistry.update("alpha", "accounts", machine) { _ in
        [["id": "claude-a", "vendor": "claude", "kind": "subscription", "background": true],
         ["id": "codex-a", "vendor": "codex", "kind": "subscription", "background": true]]
    }
    try ScopeRegistry.update("beta", "accounts", machine) { _ in [["id": "claude-b", "vendor": "claude", "kind": "subscription", "background": true]] }
    try f.start()

    // Protocol: hello, unknown methods, oversized and truncated frames, idempotency and revisions.
    let client = try WireClient(socket: f.socket)
    try require(client.hello["magic"] as? String == Wire.magic && (client.hello["generations"] as? [String: Any])?["alpha"] != nil, "hello")
    try fails("an unknown method") { _ = try client.call("nope") }
    let raw = try WireClient(socket: f.socket)
    try fails("an oversized frame") { try raw.send(String(repeating: "x", count: Wire.frameLimit + 70_000)); _ = try raw.call("ping") }
    let truncated = try WireClient(socket: f.socket)
    try truncated.send("{\"id\":1,\"method\":\"ping\"")
    _ = try f.call("ping")
    let first = try f.call("policy.set", ["scope": "ops", "changes": ["codexApproval": "on-request"], "expected": 0, "idempotency": "p1"])
    let replay = try f.call("policy.set", ["scope": "ops", "changes": ["codexApproval": "on-request"], "expected": 0, "idempotency": "p1"])
    try require(first["receipt"] as? String == "verified" && replay["replayed"] as? Bool == true, "replayed idempotency key")
    try require(try f.call("policy.set", ["scope": "ops", "changes": ["codexApproval": "never"], "expected": 0])["receipt"] as? String == "stale", "stale revision")

    // The contract: halcyond serves exactly the schema's methods, and its hello carries the required fields.
    let contract = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../docs/phases/Agents/operations-v1.schema.json")
    let schema = jsonObject(try String(contentsOf: contract, encoding: .utf8))
    let defs = schema["$defs"] as? [String: Any] ?? [:]
    let methods = (defs["method"] as? [String: Any])?["enum"] as? [String] ?? []
    let required = (defs["hello"] as? [String: Any])?["required"] as? [String] ?? []
    try require(methods.count > 20 && required.allSatisfy { client.hello[$0] != nil }, "hello matches the contract")
    try require(Set((defs["receipt"] as? [String: Any])?["enum"] as? [String] ?? []) == Set(Receipt.allCases.map(\.rawValue)), "receipts match the contract")
    for method in methods {
        do { _ = try f.call(method) } catch { try require(!"\(error)".hasPrefix("unknown method"), "\(method) is served") }
    }
    try require("\((try? f.call("not.in.contract")) as Any)" == "nil", "methods outside the contract are refused")

    // A headless Claude job: running needs the runner's PID and the agent's session; evidence is archived.
    let done = try f.call("job.submit", ["scope": "site", "prompt": "FIXTURE:succeed", "agents": ["claude"], "reason": "check"])["job"] as? String ?? ""
    try wait("the Claude job") { try f.state(done) == "succeeded" }
    let attempt = try f.attempts(done)[0]
    try require(attempt["session"] as? String != nil && attempt["reported_account"] as? String == "none" && attempt["pid"] as? Int != nil, "attempt identity recorded")
    let evidence = attempt["evidence"] as? String ?? ""
    for name in ["launch.json", "spool.ndjson", "stream.ndjson", "transcript.jsonl", "transcript.json", "record.json", "marker.json", "exit.json"] {
        try require(FileManager.default.fileExists(atPath: evidence + "/" + name), "evidence has \(name)")
    }
    let capacity = try f.call("capacity.show")["accounts"] as? [[String: Any]] ?? []
    try require(capacity.contains { $0["account"] as? String == "claude-a" && ($0["basis"] as? [[String: Any]])?.first?["used"] as? Double == 20 }, "Claude limits observed")

    // The effective account must match the routed one.
    let mismatch = try f.call("job.submit", ["scope": "site", "prompt": "FIXTURE:mismatch", "agents": ["claude"]])["job"] as? String ?? ""
    try wait("the mismatch to fail") { (try f.attempts(mismatch).first?["error"] as? String ?? "").contains("account mismatch") }
    _ = try f.call("job.cancel", ["job": mismatch])

    // Reconstruction: a crash mid-turn after a commit and a write outside, then a limit, then success after a switch.
    let story = try f.call("job.submit", ["scope": "site", "prompt": "FIXTURE:a1=commit-crash,a2=limit,a3=succeed", "agents": ["claude", "codex"],
                                          "reason": "reconstruction fixture"])["job"] as? String ?? ""
    try wait("the reconstruction job", 40) { try f.state(story) == "succeeded" }
    let chain = try f.attempts(story)
    try require(chain.map { $0["state"] as? String ?? "" } == ["failed", "switched", "succeeded"], "crash, switch, success: \(chain.map { $0["state"] ?? "" })")
    try require(chain[2]["account"] as? String == "codex-a" && chain[2]["continues"] as? String == chain[1]["id"] as? String, "linked attempt on another account")
    let firstEffects = jsonObject(try String(contentsOfFile: (chain[0]["evidence"] as? String ?? "") + "/record.json", encoding: .utf8))["effects"] as? String
    try require((firstEffects ?? "").contains("fixture work") && (firstEffects ?? "").contains("half.txt"), "commit and uncommitted change observed")
    let continuation = jsonObject(try String(contentsOfFile: (chain[2]["evidence"] as? String ?? "") + "/launch.json", encoding: .utf8))["instruction"] as? String ?? ""
    try require(continuation.contains("continuation note") && continuation.contains("fixture work"), "continuation written from records")
    let bundle = try f.call("evidence.bundle", ["job": story])["path"] as? String ?? ""
    let text = try String(contentsOfFile: bundle + "/bundle.md", encoding: .utf8)
    for heading in ["### What", "### Why", "### When", "### Authority", "### Revision", "### Effects", "### Recovery"] {
        try require(text.contains(heading), "bundle answers \(heading)")
    }
    try require(text.contains("reconstruction fixture") && text.contains("fixture work") && text.contains("not observed"), "bundle content")
    try require(FileManager.default.fileExists(atPath: bundle + "/attempts/\(chain[0]["id"] as? String ?? "")/patch.diff")
                && FileManager.default.fileExists(atPath: bundle + "/records.json"), "bundle carries patches and records")

    // Codex approvals become escalations; the answer reaches the runner.
    let approve = try f.call("job.submit", ["scope": "ops", "prompt": "FIXTURE:approve", "agents": ["codex"]])["job"] as? String ?? ""
    var request = ""
    try wait("the approval escalation") {
        request = ((try f.call("escalations.list")["escalations"] as? [[String: Any]]) ?? []).first { $0["job"] as? String == approve }?["id"] as? String ?? ""
        return !request.isEmpty
    }
    _ = try f.call("escalation.answer", ["id": request, "answer": "accept"])
    try wait("the approved job") { try f.state(approve) == "succeeded" }
    try require(jsonObject(try String(contentsOfFile: (try f.attempts(approve)[0]["evidence"] as? String ?? "") + "/launch.json", encoding: .utf8))["codexApproval"] as? String == "on-request",
                "policy reached the harness")

    // Attribution: a process inside an attempt is that attempt, even when it claims nothing.
    let who = try f.call("job.submit", ["scope": "site", "prompt": "FIXTURE:whoami", "agents": ["claude"]])["job"] as? String ?? ""
    try wait("the whoami job") { try f.state(who) == "succeeded" }
    let whoami = jsonObject(try String(contentsOfFile: f.home.path + "/whoami.json", encoding: .utf8))
    let principal = whoami["ping"] as? [String: Any] ?? [:]
    try require(principal["id"] as? String == "identity:site" && principal["identifiedBy"] as? String == "runner-process-tree", "attributed to the attempt: \(principal)")
    try require((whoami["submit"] as? String ?? "").contains("denied"), "no delegation, no submit")

    // Delegations from the CLI side: a key names an enrolled agent within its bounds.
    let issued = try f.call("delegation.issue", ["context": "alpha", "holder": "agent:bot", "ops": ["observe", "submit"], "scopes": ["site"]])
    let key = try String(contentsOfFile: issued["keyFile"] as? String ?? "", encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
    try require(try f.call("ping", ["key": key])["principal"].map { ($0 as? [String: Any])?["id"] as? String } == "agent:bot", "key identifies the agent")
    try fails("a delegated agent outside its scopes") { _ = try f.call("job.submit", ["scope": "ops", "prompt": "x", "key": key]) }
    try fails("a delegated agent issuing delegations") { _ = try f.call("delegation.issue", ["context": "alpha", "holder": "agent:x", "ops": ["observe"], "scopes": ["*"], "key": key]) }
    _ = try f.call("delegation.revoke", ["id": issued["delegation"] as? String ?? ""])
    try fails("a revoked key") { _ = try f.call("ping", ["key": key]) }

    // Two Contexts: beta's job uses beta's account and nothing of alpha's.
    let lab = try f.call("job.submit", ["scope": "lab", "prompt": "FIXTURE:succeed", "agents": ["claude"]])["job"] as? String ?? ""
    try wait("the beta job") { try f.state(lab) == "succeeded" }
    try require(try f.attempts(lab)[0]["account"] as? String == "claude-b", "beta used its own account")
    let stranded = try f.call("job.submit", ["scope": "lab", "prompt": "x", "agents": ["codex"]])["job"] as? String ?? ""
    try wait("the stranded job to block") { ((try f.job(stranded)["job"] as? [String: Any])?["outcome"] as? String ?? "").contains("no account of codex") }
    _ = try f.call("job.cancel", ["job": stranded])

    // Responsibilities fired by hand, with overlap.
    let duty = try f.call("responsibility.add", ["scope": "site", "prompt": "FIXTURE:hang", "agents": ["claude"]])["responsibility"] as? String ?? ""
    let fire = try f.call("responsibility.fire", ["id": duty])["job"] as? String ?? ""
    try wait("the hanging job to run") { try f.state(fire) == "running" && (try f.attempts(fire).first?["state"] as? String) == "running" }
    try require(try f.call("responsibility.fire", ["id": duty])["receipt"] as? String == "denied", "overlap skip")

    // Adoption: kill halcyond while the runner works; a new halcyond adopts it.
    let before = try f.call("status")
    f.kill()
    try f.start()
    let after = try f.call("status")
    try require(((after["runners"] as? [[String: Any]]) ?? []).contains { $0["id"] as? String == (try? f.attempts(fire).first?["id"] as? String) ?? "" }, "runner adopted")
    let epochs = { (s: [String: Any]) in ((s["contexts"] as? [String: Any])?["alpha"] as? [String: Any])?["epoch"] as? String }
    try require(epochs(before) == epochs(after), "the journal reopened in the same epoch")
    FileManager.default.createFile(atPath: f.home.path + "/release", contents: nil)
    try wait("the adopted job") { try f.state(fire) == "succeeded" }
    try FileManager.default.removeItem(atPath: f.home.path + "/release")

    // A killed runner: lost, effects uncertain, its surviving agent recorded.
    let victim = try f.call("job.submit", ["scope": "site", "prompt": "FIXTURE:hang", "agents": ["claude"]])["job"] as? String ?? ""
    try wait("the victim to run") { (try f.attempts(victim).first?["state"] as? String) == "running" }
    let runner = try f.attempts(victim)[0]
    let folder = machine.settings.appending(path: "evidence/alpha/attempts/\(runner["id"] as? String ?? "")").path
    let marker = jsonObject(try String(contentsOfFile: folder + "/marker.json", encoding: .utf8))
    destroy(pid_t(runner["pid"] as? Int ?? 0))
    try wait("the lost attempt") { (try f.attempts(victim).first?["state"] as? String) == "lost" }
    let lost = try f.attempts(victim)[0]
    try require((lost["effects"] as? String ?? "").contains("\"uncertain\":true") && lost["survivor"] as? Int == marker["child"] as? Int, "uncertain, survivor recorded")
    try require(try f.state(victim) == "blocked", "a lost attempt backs off")
    _ = try f.call("job.cancel", ["job": victim])
    destroy(pid_t(marker["child"] as? Int ?? 0))

    // Launch crash windows, staged while halcyond is down.
    f.kill()
    let engine = try Engine(ledger: try Ledger(path: machine.settings.appending(path: "ledgers/alpha.sqlite")), context: "alpha", machine: machine.hostname)
    let (_, never) = try engine.submit(scope: ScopeRegistry.canonical(ops), agents: ["claude"], environment: .checkout, instruction: "x", reason: "", origin: "", idempotency: nil, by: .owner)
    _ = try engine.admit(accounts: [Account(id: "claude-a", vendor: "claude", kind: "subscription", home: nil, background: true)], reserve: Defaults.reserve, survivors: [])
    let (_, ghost) = try engine.submit(scope: ScopeRegistry.canonical(site), agents: ["claude"], environment: .worktree, instruction: "x", reason: "", origin: "", idempotency: nil, by: .owner)
    let launched = try engine.admit(accounts: [Account(id: "claude-a", vendor: "claude", kind: "subscription", home: nil, background: true)], reserve: Defaults.reserve, survivors: [])
    let sleeper = Process()
    sleeper.executableURL = URL(filePath: "/bin/sleep")
    sleeper.arguments = ["60"]
    try sleeper.run()
    for launch in launched where launch.job == ghost {
        try engine.starting(launch.attempt, path: "/", base: nil, pid: sleeper.processIdentifier, pidStart: nil)
    }
    try f.start()
    try wait("no runner, no marker: launch failed") { (try f.attempts(never).first?["state"] as? String) == "launch-failed" }
    try wait("a runner without a marker: lost", 15) { (try f.attempts(ghost).first?["state"] as? String) == "lost" }
    sleeper.waitUntilExit()
    for id in [never, ghost] { _ = try f.call("job.cancel", ["job": id]) }

    // Clients that are gone before halcyond answers do not take it with them.
    let serving = try f.call("status")["pid"] as? Int
    for _ in 0..<20 {
        let fd = Platform.streamSocket()
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Array(Wire.socket(machine.settings).path.utf8)) }
        _ = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        close(fd)
    }
    try require(try f.call("status")["pid"] as? Int == serving, "a client that leaves early")

    // Sessions on the fixture's own tmux server: waiting while detached escalates; input clears it.
    let opened = try f.call("session.open", ["scope": "site", "agent": "shell"])
    let session = opened["session"] as? String ?? ""
    try require(((try f.call("sessions.list")["sessions"] as? [[String: Any]]) ?? []).contains { $0["id"] as? String == session }, "session listed")
    _ = try f.call("session.hook", ["session": session, "event": ["hook_event_name": "Notification", "message": "waiting"]])
    try require(((try f.call("escalations.list")["escalations"] as? [[String: Any]]) ?? []).contains { $0["session"] as? String == session }, "waiting while detached")
    func bar() throws -> String { try output(["tmux", "-u", "-L", f.tmux, "list-windows", "-a", "-F", "#{E:window-status-format}|#{E:status-right}"]) }
    let marked = try bar()
    try require(marked.contains("1 shell #[fg=yellow]●") && marked.contains("● site"), "the bar marks the tab that waits and names its scope: \(marked)")
    _ = try f.call("session.hook", ["session": session, "event": ["hook_event_name": "UserPromptSubmit"]])
    try require(!((try f.call("escalations.list")["escalations"] as? [[String: Any]]) ?? []).contains { $0["session"] as? String == session }, "input clears it")
    try require(try !bar().contains("●"), "the bar's mark clears too")
    _ = try f.call("session.close", ["session": session])
    try require(((try f.call("sessions.list", ["all": true])["sessions"] as? [[String: Any]]) ?? []).first { $0["id"] as? String == session }?["state"] as? String == "ended", "session ended")

    // A delta opens in nvim. Only one of the scope's own can be named.
    for file in ["../../etc/passwd", "SPEC.md", "deltas/TEMPLATE.md", "+q"] {
        try require((try? f.call("session.open", ["scope": "site", "agent": "deltas", "file": file])) == nil, "\(file) is not a delta")
    }
    try require((try? f.call("session.open", ["scope": "site", "agent": "deltas"])) == nil, "deltas need a file")
    let nvim = f.home.appending(path: ".local/bin/nvim")
    try "#!/bin/sh\nprintf '%s' \"$PWD $*\" > \"$HOME/nvim-ran\"\nsleep 60\n".write(to: nvim, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: nvim.path)
    let sitePath = try f.call("sessions.list", ["all": true])["sessions"] as? [[String: Any]] ?? []
    let siteRoot = sitePath.first { $0["id"] as? String == session }?["scope"] as? String ?? ""
    let delta = ScopeDiscovery.inventory(URL(filePath: siteRoot, directoryHint: .isDirectory)).first?.file ?? ""
    let reading = try f.call("session.open", ["scope": "site", "agent": "deltas", "file": delta])["session"] as? String ?? ""
    let ran = f.home.appending(path: "nvim-ran")
    try wait("nvim to start") { (try? String(contentsOf: ran, encoding: .utf8)) == "\(siteRoot) \(delta)" }
    let tab = try output(["tmux", "-u", "-L", f.tmux, "list-windows", "-a", "-F", "#{@halcyon} #{window_name}"])
    try require(tab.contains("\(reading) deltas"), "a delta has its own tab: \(tab)")
    _ = try f.call("session.close", ["session": reading])

    // Accounts: who is signed in, a named account or none, and a label in the terminal.
    let claude = try f.call("account.status", ["context": "alpha", "account": "claude-a"])
    try require(claude["signedIn"] as? Bool == true && claude["identity"] as? String == "a#b@example.invalid · Studio · max", "Claude identity")
    try require(try f.call("account.status", ["context": "alpha", "account": "codex-a"])["identity"] as? String == "fixture · plus", "Codex identity")
    try require((try? f.call("session.open", ["scope": "site", "account": "claude-typo"])) == nil, "an unknown account opens nothing")
    try require((try? f.call("session.open", ["scope": "site", "agent": "codex", "account": "claude-a"])) == nil, "an account of another vendor opens nothing")
    let named = try f.call("session.open", ["scope": "site", "account": "claude-a"])["session"] as? String ?? ""
    let entry = (try f.call("sessions.list")["sessions"] as? [[String: Any]])?.first { $0["id"] as? String == named }
    try require(entry?["agent"] as? String == "claude" && entry?["account"] as? String == "claude-a", "the account decides the agent")
    func windows(_ format: String) throws -> [String] {
        try output(["tmux", "-u", "-L", f.tmux, "list-windows", "-a", "-F", format]).split(separator: "\n").map(String.init)
    }
    try require(try windows("#{E:status-left}|#{E:window-status-format}").contains { $0.contains("site · alpha") && $0.contains("1 claude-a") }, "the tab shows its scope and account")
    try require(try output(["tmux", "-L", f.tmux, "show-options", "-gv", "mouse"]) == "on\n", "agent terminal defaults")

    // A second account from one vendor never shares the first one's sign-in.
    let cli = URL(filePath: f.halcyond).deletingLastPathComponent().appending(path: "halcyon").path
    _ = try output([cli, "account", "add", "beta", "claude-c", "--vendor", "claude", "--kind", "subscription"])
    let added = (try ScopeRegistry.settings("beta", machine)["accounts"] as? [[String: Any]])?.last
    let own = machine.settings.appending(path: "accounts/beta/claude-c").path
    try require(added?["id"] as? String == "claude-c" && (added?["home"] as? String).map { URL(filePath: $0).path } == own
                && FileManager.default.fileExists(atPath: own), "own folder for a second account")

    // Tabs: one terminal session per scope. A tab never carries another tab's account, and closing one leaves the rest.
    let tabA = try f.call("session.open", ["scope": "lab", "account": "claude-c"]), tabB = try f.call("session.open", ["scope": "lab", "account": "claude-b"])
    let tabC = try f.call("session.open", ["scope": "lab", "account": "claude-b"])
    try require(Set([tabA, tabB, tabC].map { $0["tmux"] as? String }) == ["lab"] && Set([tabA, tabB, tabC].map { $0["window"] as? String }).count == 3, "one scope, three tabs")
    func environment(_ reply: [String: Any]) throws -> String {
        let pid = try output(["tmux", "-L", f.tmux, "display-message", "-p", "-t", reply["window"] as? String ?? "", "#{pane_pid}"]).trimmingCharacters(in: .whitespacesAndNewlines)
        #if os(Linux)
        return " " + (try String(contentsOfFile: "/proc/\(pid)/environ", encoding: .utf8)).replacingOccurrences(of: "\0", with: " ")
        #else
        return try output(["ps", "-E", "-ww", "-o", "command=", "-p", pid])
        #endif
    }
    // A terminal without a locale still shows symbols, not "_".
    let terminal = Process(), typed = Pipe()
    terminal.executableURL = URL(filePath: "/usr/bin/script")
    #if os(Linux)
    terminal.arguments = ["-q", "-c", "'\(cli)' relay attach \(tabA["session"] as? String ?? "")", "/dev/null"]
    #else
    terminal.arguments = ["-q", "/dev/null", cli, "relay", "attach", tabA["session"] as? String ?? ""]
    #endif
    terminal.environment = ProcessInfo.processInfo.environment.filter { $0.key != "LANG" && !$0.key.hasPrefix("LC_") }.merging(["TERM": "xterm-256color"]) { $1 }
    (terminal.standardInput, terminal.standardOutput) = (typed, FileHandle.nullDevice)
    try terminal.run()
    try wait("a Unicode terminal") { try output(["tmux", "-L", f.tmux, "list-clients", "-F", "#{client_utf8}"]) == "1\n" }
    // An image that comes among the keys goes to the agent's tab this terminal shows, as a file and its path.
    let image = Data([137, 80, 78, 71, 13, 10, 26, 10] + [UInt8](repeating: 7, count: 300_000)), pasted = f.home.appending(path: ".cache/halcyon/pasted")
    func kept() -> [String] { (try? FileManager.default.contentsOfDirectory(atPath: pasted.path)) ?? [] }
    func pane(_ window: Any?) throws -> String { try output(["tmux", "-L", f.tmux, "capture-pane", "-p", "-J", "-t", window as? String ?? ""]) }
    typed.fileHandleForWriting.write(Paste.frame(key: Relay.pasteKeys[0], image: image))
    try wait("an agent's tab gets the image") { try kept().first.map { try pane(tabA["window"]).contains($0) } == true }
    try require(kept().count == 1 && FileManager.default.contents(atPath: pasted.appending(path: kept()[0]).path) == image, "the image arrives whole")
    typed.fileHandleForWriting.write(Paste.frame(key: Relay.pasteKeys[0], image: Data("text".utf8)))
    let log = machine.settings.appending(path: "logs/paste.log")
    try wait("only an image") { (try? String(contentsOf: log, encoding: .utf8))?.contains("not a PNG") == true }
    let plain = try f.call("session.open", ["scope": "lab", "agent": "shell"])
    _ = try output(["tmux", "-L", f.tmux, "select-window", "-t", plain["window"] as? String ?? ""])
    _ = try output(["tmux", "-L", f.tmux, "send-keys", "-t", plain["window"] as? String ?? "", "cat -v", "Enter"])
    try wait("a program in the shell") { try pane(plain["window"]).contains("cat -v") }
    usleep(500_000)
    // The terminal's own editing takes one Ctrl+V to pass the next.
    for _ in 0..<2 { typed.fileHandleForWriting.write(Paste.frame(key: Relay.pasteKeys[0], image: image)) }
    typed.fileHandleForWriting.write(Data("z\r".utf8))
    try wait("a shell's tab gets the key instead") { try pane(plain["window"]).contains("^Vz") }
    try require(kept().count == 1, "a shell's tab gets no image")
    _ = try f.call("session.close", ["session": plain["session"] as? String ?? ""])
    _ = try output(["tmux", "-L", f.tmux, "detach-client", "-s", "=lab"])
    terminal.waitUntilExit()
    try require(try environment(tabA).contains(" CLAUDE_CONFIG_DIR=") && !environment(tabB).contains(" CLAUDE_CONFIG_DIR="), "each tab has its own account's folder")
    try require(try environment(tabB).contains(" PATH=\(f.home.path)/.local/bin:"), "a tab finds the owner's tools")
    try require((try? f.call("session.open", ["scope": "lab", "agent": "ssh", "host": "-oProxyCommand=touch /tmp/x"])) == nil, "an option is not a host")
    try require((try? f.call("session.open", ["scope": "lab", "agent": "ssh"])) == nil, "SSH needs a host")
    let link = try f.call("session.open", ["scope": "lab", "agent": "ssh", "host": "nowhere.invalid"])
    let pane = link["window"] as? String ?? ""
    func shown() throws -> String { try output(["tmux", "-L", f.tmux, "capture-pane", "-p", "-t", pane]) }
    try wait("a failed connection to stay open and say why") { let text = try shown(); return text.contains("ssh: no route") && text.contains("Enter reconnects") }
    _ = try f.call("session.close", ["session": tabB["session"] as? String ?? ""])
    let open = (try f.call("sessions.list")["sessions"] as? [[String: Any]] ?? []).filter { $0["tmux"] as? String == "lab" }
    try require(Set(open.compactMap { $0["id"] as? String }) == Set([tabA, tabC, link].compactMap { $0["session"] as? String }), "closing one tab leaves the rest")
    try require(open.contains { $0["host"] as? String == "nowhere.invalid" && $0["agent"] as? String == "ssh" }, "SSH tab listed")
    _ = try output(["tmux", "-L", f.tmux, "send-keys", "-t", pane, "Enter"])
    try wait("a reconnected tab to close when the remote shell ends") { try !windows("#{window_id}").contains(pane) }
    for tab in [tabA, tabC] { _ = try f.call("session.close", ["session": tab["session"] as? String ?? ""]) }

    // Another machine: its own `halcyon open` gets the rest of the line, through the owner's own ssh command.
    let wrapper = f.home.appending(path: "my-ssh")
    try "#!/bin/sh\nprintf '%s\\n' \"$@\"\n".write(to: wrapper, atomically: true, encoding: .utf8)
    chmod(wrapper.path, 0o755)
    try f.configure(#", "ssh": "~/my-ssh", "machines": ["box"]"#)
    try require(try output([cli, "open", "box", "it's", "--agent", "codex"]) == "box\nPATH=\"$HOME/.local/bin:$PATH\" halcyon open 'it'\\''s' '--agent' 'codex'\n", "another machine opens its own scope")
    try f.configure(#", "machines": ["-oProxyCommand=x"]"#)
    try fails("an option is not a machine") { _ = try ScopeMachine.load(home: f.home, hostname: "x") }
    try f.configure("")

    // Snapshot and restore: the generation goes up; another machine's snapshot is history only.
    let snapshot = try f.call("snapshot")["path"] as? String ?? ""
    let generation = ((try f.call("status")["contexts"] as? [String: Any])?["alpha"] as? [String: Any])?["generation"] as? Int ?? 0
    f.kill()
    let restore = Process()
    restore.executableURL = URL(filePath: f.halcyond)
    restore.arguments = ["restore", snapshot]
    restore.standardOutput = FileHandle.nullDevice
    try restore.run()
    restore.waitUntilExit()
    try require(restore.terminationStatus == 0, "restore ran")
    try f.start()
    try require(((try f.call("status")["contexts"] as? [String: Any])?["alpha"] as? [String: Any])?["generation"] as? Int == generation + 1, "generation raised")
    f.kill()
    var manifest = jsonObject(try String(contentsOfFile: snapshot + "/manifest.json", encoding: .utf8))
    manifest["machine"] = "elsewhere"
    try jsonText(manifest).write(toFile: snapshot + "/manifest.json", atomically: true, encoding: .utf8)
    let foreign = Process()
    foreign.executableURL = URL(filePath: f.halcyond)
    foreign.arguments = ["restore", snapshot]
    foreign.standardOutput = FileHandle.nullDevice
    try foreign.run()
    foreign.waitUntilExit()
    try f.start()
    try require(try f.call("job.submit", ["scope": "site", "prompt": "x"])["receipt"] as? String == "denied", "foreign history admits no work")
}

// MARK: Pasted images

func pasteChecks(_ root: URL) throws {
    let folder = root.appending(path: "pasted"), png = Data([137, 80, 78, 71, 13, 10, 26, 10, 1])
    let old = try Paste.keep(png, in: folder, now: Date())
    let next = try Paste.keep(png, in: folder, now: Date().addingTimeInterval(90_000))
    func mode(_ url: URL) throws -> Int? { try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int }
    try require(try mode(folder) == 0o700 && mode(next) == 0o600 && !FileManager.default.fileExists(atPath: old.path), "private, and kept for a day")
    try fails("not an image") { _ = try Paste.keep(Data("x".utf8), in: folder, now: Date()) }
    try require(Paste.typed("/home/me/a-1.png\n") == Data("\u{1B}[200~/home/me/a-1.png\u{1B}[201~".utf8), "a path is typed as a paste")
    for bad in ["", "a.png", "/a.png\nrm", "/a b.png", "/a\u{1B}[201~.png", "/a.sh"] { try require(Paste.typed(bad) == nil, "refused: \(bad.debugDescription)") }
    // Frames come out whole however the terminal cuts them, and keys around them keep their order.
    let key = Relay.pasteKeys[1], stream = Data("a".utf8) + Paste.frame(key: key, image: png) + Data("b\u{1B}é".utf8) + Paste.frame(key: key, image: png) + [0xFF] + Data("c".utf8)
    for size in [1, 2, 7, stream.count] {
        var reader = Paste.Reader(), keys = Data(), images = 0
        for start in stride(from: 0, to: stream.count, by: size) {
            var part = Data(stream[start..<min(start + size, stream.count)])
            while let step = reader.next(&part) {
                switch step {
                case .typed(let typed): keys += typed
                case .image(let image, let pressed): images += 1; keys += [UInt8(ascii: "0") + UInt8(images)]; try require(image == png && pressed == key, "a whole frame")
                case .ping: throw Failure(description: "a question nobody asked")
                }
            }
        }
        try require(images == 2 && keys == Data("a1b\u{1B}é2".utf8) + [0xFF] + Data("c".utf8), "pieces of \(size): \(Array(keys))")
    }
    for size in [1, 3, 64] {
        var reader = Paste.Reader(), pings = 0, keys = Data(), stream = Data("a".utf8) + Paste.ping + Data("b".utf8) + Paste.ping
        while !stream.isEmpty {
            var part = Data(stream.prefix(size))
            stream = Data(stream.dropFirst(size))
            while let step = reader.next(&part) { if step == .ping { pings += 1 } else if case .typed(let typed) = step { keys += typed } }
        }
        try require(pings == 2 && keys == Data("ab".utf8), "questions between keys, in pieces of \(size)")
    }
    #if os(macOS)
    // A copied file also offers its path as text, and is still an image. Text alone, other files and several files are not.
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                        isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
          let picture = bitmap.representation(using: .png, properties: [:]), let photo = bitmap.representation(using: .jpeg, properties: [:]),
          let tiff = bitmap.tiffRepresentation else { throw ScopeError("no picture to copy") }
    let shot = root.appending(path: "a shot.png"), jpeg = root.appending(path: "photo.jpg"), notes = root.appending(path: "notes.txt")
    for (file, data) in [(shot, picture), (jpeg, photo), (notes, Data("x".utf8))] { try data.write(to: file) }
    func copied(_ files: [URL], _ rest: [NSPasteboard.PasteboardType: Data] = [:]) -> Data? {
        board.clearContents()
        if !files.isEmpty { board.writeObjects(files as [NSURL]) }
        for (type, data) in rest { board.setData(data, forType: type) }
        return CopiedImage.png(board)
    }
    let path = [NSPasteboard.PasteboardType.string: Data(shot.path.utf8)]
    try require(copied([shot], path) == picture, "a copied image file")
    try require(copied([jpeg])?.starts(with: png.prefix(8)) == true && copied([], [.tiff: tiff])?.starts(with: png.prefix(8)) == true, "other formats become PNG")
    try require(copied([], [.png: picture]) == picture, "a copied picture")
    try require(copied([], path) == nil && copied([], [.png: picture].merging(path) { $1 }) == nil && copied([notes]) == nil && copied([shot, jpeg]) == nil,
                "text, another file or several files paste as before")
    #endif
    // The relay: keys and output pass, Ctrl+V waits for its answer, later keys stay behind it, and the size and exit status carry over.
    let screen = posix_openpt(O_RDWR | O_NOCTTY)
    guard grantpt(screen) == 0, unlockpt(screen) == 0, let name = ptsname(screen) else { throw Failure(description: "no terminal") }
    let terminal = open(name, O_RDWR | O_NOCTTY)
    defer { close(terminal); close(screen) }
    var size = winsize(ws_row: 33, ws_col: 111, ws_xpixel: 0, ws_ypixel: 0), before = termios(), after = termios()
    _ = ioctl(terminal, UInt(TIOCSWINSZ), &size)
    tcgetattr(terminal, &before)
    let seen = Mutex(Data()), status = Mutex<Int32?>(nil), asked = Mutex(0)
    Thread.detachNewThread {
        var buffer = [UInt8](repeating: 0, count: 4096)
        while case let count = read(screen, &buffer, buffer.count), count > 0 || errno == EINTR {
            if count > 0 { let part = Data(buffer[..<count]); seen.withLock { $0 += part } }
        }
    }
    func text() -> String { seen.withLock { String(decoding: $0, as: UTF8.self) } }
    func type(_ keys: String) { _ = Data(keys.utf8).withUnsafeBytes { write(screen, $0.baseAddress, $0.count) } }
    // Two images, then one that is never answered. "a" PATH "b" ^V "c" ^V "d" is 11 bytes.
    try Relay.start(["/bin/sh", "-c", "stty size; stty raw -echo; echo ready; dd bs=1 count=11 2>/dev/null | od -An -c; exit 7"],
                    input: terminal, output: terminal, limit: 1, side: .mac { _, done in
        let turn = asked.withLock { $0 += 1; return $0 }
        if turn == 3 { return }
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { done(turn == 1 ? Data("PATH!".utf8) : nil) }
    }) { code in status.withLock { $0 = code } }
    try wait("the relayed program") { text().contains("ready") }
    type("a"); usleep(50_000)
    for (key, later) in [("\u{16}", "b"), ("\u{16}", "c"), ("\u{16}", "d")] {
        type(key); usleep(50_000); type(later)
        usleep(later == "d" ? 1_300_000 : 500_000)
    }
    try wait("the program to end") { status.withLock { $0 } != nil }
    tcgetattr(terminal, &after)
    let shown = text().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    try require(shown.contains("33 111") && shown.contains("a P A T H ! b 026 c 026 d"), "relayed: \(shown)")
    try require(status.withLock { $0 } == 7 && before.c_lflag == after.c_lflag & ~tcflag_t(PENDIN), "exit status and terminal settings")

    // A new size reaches the program. Not a shell: those take the terminal themselves, and SSH does not.
    status.withLock { $0 = nil }
    try Relay.start([Bundle.main.executablePath ?? "", "fake-ssh"], input: terminal, output: terminal,
                    side: .mac { _, done in done(nil) }) { code in status.withLock { $0 = code } }
    try wait("the resized program") { text().contains("up") }
    size = winsize(ws_row: 44, ws_col: 122, ws_xpixel: 0, ws_ypixel: 0)
    _ = ioctl(terminal, UInt(TIOCSWINSZ), &size)
    try wait("a new size to arrive") { kill(getpid(), SIGWINCH); return status.withLock { $0 } != nil }
    try require(status.withLock { $0 } == 44, "the program sees the new size")
    // A connection that stops answering says so and ends. One whose other relay answers may stay silent.
    func relayed(_ program: [String], _ keys: String = "", _ end: Double = 2.6) throws -> (status: Int32?, text: String) {
        status.withLock { $0 = nil }; seen.withLock { $0 = Data() }
        try Relay.start(program, input: terminal, output: terminal, patience: Relay.Patience(ask: 0.3, warn: 1.7, end: end),
                        side: .mac { _, done in done(nil) }) { code in status.withLock { $0 = code } }
        if !keys.isEmpty { try wait("the warning") { text().contains("No answer") }; type(keys) }
        try wait("the connection to end") { status.withLock { $0 } != nil }
        return (status.withLock { $0 }, text())
    }
    let silent = try relayed(["/bin/sh", "-c", "stty raw -echo; printf '\\0'; sleep 30"])
    try require(silent.status == Relay.silent && silent.text.contains("No answer. Giving up in"), "a silent connection: \(silent)")
    let left = try relayed(["/bin/sh", "-c", "stty raw -echo; printf '\\0'; sleep 30"], "\u{3}", 60)
    try require(left.status == Relay.silent, "Ctrl+C leaves a silent connection: \(left)")
    try require(try relayed(["/bin/sh", "-c", "printf '\\0'; exit 255"]).status == Relay.lost, "SSH gives up on a connection that worked")
    try require(try relayed(["/bin/sh", "-c", "exit 255"]).status == 255, "SSH never connected")
    // Keys that arrive in one piece with a question leave neither waiting, though the program shows nothing.
    for piece in [Data("k".utf8) + Paste.ping, Paste.ping + Data("k".utf8)] {
        var keys: [Int32] = [-1, -1], out: [Int32] = [-1, -1]
        try require(pipe(&keys) == 0 && pipe(&out) == 0, "pipes")
        defer { for fd in keys + out { close(fd) } }
        let ended = Mutex<Int32?>(nil)
        try Relay.start(["/bin/sh", "-c", "stty raw -echo; sleep 1.5; head -c 1 >/dev/null; sleep 1; exit 6"], input: keys[0], output: out[1],
                        side: .other { _, done in done(nil) }) { code in ended.withLock { $0 = code } }
        usleep(1_200_000)
        _ = piece.withUnsafeBytes { write(keys[1], $0.baseAddress, $0.count) }
        usleep(700_000)
        var answers = [UInt8](repeating: 1, count: 64)
        let count = read(out[0], &answers, answers.count)
        try require(count == 2 && answers.prefix(2) == [0, 0], "a greeting and an answer: \(answers.prefix(max(0, count)))")
        try wait("the program to get its key", 8) { ended.withLock { $0 } == 6 }
    }
    let quiet = try relayed([Bundle.main.executablePath ?? "", "fake-other"])
    try require(quiet.status == 3 && !quiet.text.contains("No answer"), "the other relay answers for a quiet program: \(quiet)")
}

// MARK: Main

switch CommandLine.arguments.dropFirst().first {
case "fake-claude": fakeClaude()
case "fake-codex": fakeCodex()
case "fake-ssh":
    // Ends with the number of rows once the terminal says it has a new size.
    signal(SIGWINCH) { _ in
        var size = winsize()
        _ = ioctl(0, UInt(TIOCGWINSZ), &size)
        _exit(Int32(size.ws_row))
    }
    _ = write(1, "up\n", 3)
    sleep(30)
    _exit(1)
case "fake-other":
    // The other machine's side, around a program that is quiet for longer than the test waits.
    try Relay.start(["/bin/sh", "-c", "sleep 5; exit 3"], side: .other { _, done in done(nil) }) { exit($0) }
    dispatchMain()
default: break
}

let fixture = try Fixture()
do {
    try digestChecks()
    try pickerChecks()
    try homeChecks()
    try homeManageChecks()
    try pasteChecks(fixture.root)
    try engineChecks(fixture.root)
    try daemonChecks(fixture)
    fixture.cleanup()
    print("PASS · operations")
} catch {
    let log = (try? String(contentsOf: fixture.root.appending(path: "halcyond.log"), encoding: .utf8)) ?? ""
    FileHandle.standardError.write(Data("Operations checks failed · \(error)\n\(log.suffix(2000))\n".utf8))
    fixture.cleanup()
    exit(1)
}
