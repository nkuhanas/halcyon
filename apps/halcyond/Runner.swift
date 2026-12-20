import Darwin
import Foundation
import Operations

/// `halcyond runner <attempt folder>`: owns one agent and its pipes, outside halcyond.
/// Appends every event to the spool, writes a marker when live and an exit record before it exits.
@MainActor
final class Runner {
    let dir: URL
    var launch: [String: Any]
    let vendor, kind: String
    var child: pid_t = 0
    var stdin: FileHandle?
    var buffer = Data()
    var outcome: (AttemptState, String?)?
    var cancelled = false
    var sources: [any DispatchSourceProtocol] = []
    // Codex
    var next = 10
    var thread: String?
    var turn: String?
    var waiting: [Int: String] = [:]

    init(_ dir: URL) throws {
        self.dir = dir
        guard let launch = readJSON(dir.appending(path: "launch.json")) else { throw Failure("no launch.json in \(dir.path)") }
        self.launch = launch
        vendor = launch["vendor"] as? String ?? ""
        kind = launch["kind"] as? String ?? ""
    }

    var spoolURL: URL { dir.appending(path: "spool.ndjson") }

    func emit(_ event: [String: Any]) {
        var event = event
        event["at"] = Date().timeIntervalSince1970
        append(jsonText(event), spoolURL)
    }

    func start() throws {
        let fm = FileManager.default
        _ = try fm.folder(dir.appending(path: "inbox"))
        let executable = launch["executable"] as? String ?? ""
        let arguments = launch["arguments"] as? [String] ?? []
        let env = launch["env"] as? [String: String] ?? [:]
        let cwd = launch["cwd"] as? String ?? "/"
        var input: [Int32] = [0, 0], output: [Int32] = [0, 0]
        guard pipe(&input) == 0, pipe(&output) == 0 else { throw Failure("no pipes") }
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_adddup2(&actions, input[0], 0)
        posix_spawn_file_actions_adddup2(&actions, output[1], 1)
        posix_spawn_file_actions_addopen(&actions, 2, dir.appending(path: "agent.err").path, O_WRONLY | O_CREAT | O_APPEND, 0o600)
        posix_spawn_file_actions_addchdir(&actions, cwd)
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT))
        posix_spawnattr_setpgroup(&attributes, 0)
        child = try System.spawn(executable, arguments, env: env, actions: &actions, attributes: &attributes)
        close(input[0])
        close(output[1])
        stdin = FileHandle(fileDescriptor: input[1], closeOnDealloc: true)
        let me = getpid()
        try writeJSON(["pid": Int(me), "start": System.started(me) ?? 0, "nonce": launch["nonce"] ?? "",
                       "child": Int(child), "childStart": System.started(child) ?? 0], dir.appending(path: "marker.json"))

        let read = DispatchSource.makeReadSource(fileDescriptor: output[0], queue: .main)
        let fd = output[0]
        read.setEventHandler { MainActor.assumeIsolated { self.drain(fd) } }
        read.resume()
        let exit = DispatchSource.makeProcessSource(identifier: child, eventMask: .exit, queue: .main)
        exit.setEventHandler { MainActor.assumeIsolated { self.drain(fd); self.finish() } }
        exit.resume()
        signal(SIGTERM, SIG_IGN)
        let term = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        term.setEventHandler { MainActor.assumeIsolated { self.cancel() } }
        term.resume()
        let inboxFD = open(dir.appending(path: "inbox").path, O_EVTONLY)
        let inbox = DispatchSource.makeFileSystemObjectSource(fileDescriptor: inboxFD, eventMask: .write, queue: .main)
        inbox.setEventHandler { MainActor.assumeIsolated { self.answers() } }
        inbox.resume()
        sources = [read, exit, term, inbox]

        let instruction = launch["instruction"] as? String ?? ""
        if vendor == "claude" {
            write(ClaudeStream.prompt(instruction))
            try? stdin?.close()
            stdin = nil
        } else {
            write(CodexWire.request(1, "initialize", ["clientInfo": ["name": "halcyon", "title": "Halcyon", "version": "1"]]))
        }
    }

    func write(_ text: String) {
        guard let stdin else { return }
        do { try stdin.write(contentsOf: Data(text.utf8)) } catch { emit(["type": "error", "text": "agent input closed"]) }
    }

    func drain(_ fd: Int32) {
        var chunk = [UInt8](repeating: 0, count: 65536)
        while true {
            let count = Darwin.read(fd, &chunk, chunk.count)
            guard count > 0 else { break }
            buffer.append(contentsOf: chunk[0..<count])
            if count < chunk.count { break }
        }
        while let end = buffer.firstIndex(of: 10) {
            let line = buffer[buffer.startIndex..<end]
            buffer.removeSubrange(buffer.startIndex...end)
            guard !line.isEmpty else { continue }
            let text = String(decoding: line, as: UTF8.self)
            append(text, dir.appending(path: "stream.ndjson"))
            guard let message = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { continue }
            vendor == "claude" ? claude(message) : codex(message)
        }
    }

    // MARK: Claude

    func claude(_ message: [String: Any]) {
        for event in ClaudeStream.events(message) {
            emit(event)
            switch event["type"] as? String {
            case "started":
                let session = event["session"] as? String ?? ""
                if !check(reported: event["reported"] as? String) { return }
                let folder = launch["folder"] as? String ?? ""
                emit(["type": "transcript", "path": ClaudeStream.transcript(folder: folder, cwd: launch["cwd"] as? String ?? "", session: session)])
            case "turn":
                if event["status"] as? String == "completed" { outcome = (.succeeded, nil) }
                else if event["limited"] as? Bool == true { outcome = (.switched, event["error"] as? String) }
                else { outcome = (.failed, event["error"] as? String ?? event["subtype"] as? String) }
            default: break
            }
        }
    }

    /// The routed account must be the one the harness reports, before any work.
    func check(reported: String?) -> Bool {
        let account = Account(id: "", vendor: vendor, kind: kind, home: nil, background: true)
        guard account.matches(reported: reported) == false else { return true }
        outcome = (.failed, "account mismatch: routed a \(kind) account, the harness reported \(reported ?? "nothing")")
        emit(["type": "error", "text": outcome?.1 ?? ""])
        kill(-child, SIGTERM)
        return false
    }

    // MARK: Codex

    func request(_ method: String, _ params: [String: Any]) {
        next += 1
        waiting[next] = method
        write(CodexWire.request(next, method, params))
    }

    func codex(_ message: [String: Any]) {
        let method = message["method"] as? String
        let params = message["params"] as? [String: Any] ?? [:]
        if let method, let id = message["id"] {
            // A request from the server.
            if method.hasSuffix("requestApproval") {
                emit(["type": "approval", "request": id, "method": method,
                      "detail": params.filter { ["command", "cwd", "reason", "grantRoot", "itemId"].contains($0.key) }])
            } else {
                write(jsonText(["id": id, "error": ["code": -32601, "message": "Halcyon does not answer \(method)"]]) + "\n")
                emit(["type": "note", "text": "declined server request \(method)"])
            }
            return
        }
        if let method {
            switch method {
            case "turn/completed":
                let turn = params["turn"] as? [String: Any] ?? [:]
                let status = turn["status"] as? String ?? "failed"
                let error = turn["error"] as? [String: Any]
                let info = jsonText(error?["codexErrorInfo"] ?? NSNull())
                emit(["type": "turn", "status": status, "error": error?["message"] ?? NSNull()])
                switch status {
                case "completed": outcome = (.succeeded, nil)
                case "interrupted": outcome = (cancelled ? .cancelled : .failed, "interrupted")
                default: outcome = (info.contains("sageLimit") ? .switched : .failed, error?["message"] as? String ?? info)
                }
                request("account/rateLimits/read", [:])
                DispatchQueue.main.asyncAfter(deadline: .now() + 5) { MainActor.assumeIsolated { self.stop() } }
            case "account/rateLimits/updated":
                if let limits = params["rateLimits"] as? [String: Any] {
                    emit(["type": "limit", "source": "codex account/rateLimits/updated", "windows": CodexWire.limits(limits)])
                }
            case "turn/started":
                turn = (params["turn"] as? [String: Any])?["id"] as? String
            default: break
            }
            return
        }
        guard let id = (message["id"] as? NSNumber)?.intValue else { return }
        let result = message["result"] as? [String: Any] ?? [:]
        if let error = message["error"] as? [String: Any] {
            let text = error["message"] as? String ?? "error"
            emit(["type": "error", "text": "\(waiting[id] ?? "request") failed: \(text)"])
            if waiting[id] != "account/rateLimits/read" {
                outcome = (.failed, text)
                stop()
            }
            return
        }
        if id == 1 {
            write(CodexWire.notification("initialized"))
            request("account/read", [:])
            return
        }
        switch waiting.removeValue(forKey: id) {
        case "account/read":
            let reported = (result["account"] as? [String: Any])?["type"] as? String
            emit(["type": "account", "reported": reported ?? NSNull()])
            guard check(reported: reported) else { return }
            var params: [String: Any] = ["cwd": launch["cwd"] as? String ?? ""]
            if let sandbox = launch["codexSandbox"] as? String { params["sandbox"] = sandbox }
            if let approval = launch["codexApproval"] as? String { params["approvalPolicy"] = approval }
            if let model = launch["model"] as? String { params["model"] = model }
            if let resume = launch["resume"] as? String {
                params["threadId"] = resume
                request("thread/resume", params)
            } else {
                request("thread/start", params)
            }
            launch["reported"] = reported
        case "thread/start", "thread/resume":
            let thread = result["thread"] as? [String: Any] ?? [:]
            self.thread = thread["id"] as? String
            emit(["type": "started", "session": self.thread ?? "", "reported": launch["reported"] ?? NSNull(),
                  "version": thread["cliVersion"] ?? NSNull(), "model": result["model"] ?? NSNull()])
            if let path = thread["path"] as? String { emit(["type": "transcript", "path": path]) }
            request("turn/start", ["threadId": self.thread ?? "", "input": [["type": "text", "text": launch["instruction"] as? String ?? ""]]])
        case "account/rateLimits/read":
            if let limits = result["rateLimits"] as? [String: Any] {
                emit(["type": "limit", "source": "codex account/rateLimits/read", "windows": CodexWire.limits(limits)])
            }
            stop()
        default: break
        }
    }

    /// Delivers approvals halcyond placed in the inbox.
    func answers() {
        let inbox = dir.appending(path: "inbox")
        for name in ((try? FileManager.default.contentsOfDirectory(atPath: inbox.path)) ?? []).sorted() where name.hasSuffix(".json") {
            let file = inbox.appending(path: name)
            guard let answer = readJSON(file), let request = answer["request"] else { continue }
            write(CodexWire.reply(request, ["decision": CodexWire.approval(answer["answer"] as? String ?? "decline")]))
            emit(["type": "answered", "request": request, "answer": answer["answer"] ?? "decline"])
            try? FileManager.default.moveItem(at: file, to: inbox.appending(path: name + ".done"))
        }
    }

    // MARK: Ending

    func stop() {
        try? stdin?.close()
        stdin = nil
        kill(-child, SIGTERM)
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { MainActor.assumeIsolated { _ = kill(-self.child, SIGKILL) } }
    }

    func cancel() {
        cancelled = true
        outcome = (.cancelled, "cancelled")
        emit(["type": "note", "text": "cancel requested"])
        stop()
    }

    func finish() {
        var status: Int32 = 0
        waitpid(child, &status, 0)
        let end = outcome ?? (.failed, "the agent exited without a result (status \(status))")
        emit(["type": "exit", "outcome": end.0.rawValue, "error": end.1 ?? NSNull(), "status": Int(status)])
        try? writeJSON(["outcome": end.0.rawValue, "error": end.1 ?? NSNull(), "status": Int(status), "at": Date().timeIntervalSince1970],
                       dir.appending(path: "exit.json"))
        exit(0)
    }
}
