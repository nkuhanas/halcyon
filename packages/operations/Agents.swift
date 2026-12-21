import Foundation

/// Adapters map each harness to one set of spool events:
/// started, limit, approval, turn, transcript, note and error. The runner writes them; halcyond reads them.
package enum ClaudeStream {
    package static func arguments(mode: String?, resume: String?, model: String?, settings: String?) -> [String] {
        var args = ["-p", "--output-format", "stream-json", "--input-format", "stream-json", "--verbose"]
        if let settings { args += ["--settings", settings] }
        if let mode, mode != "default" { args += ["--permission-mode", mode] }
        if let resume { args += ["--resume", resume] }
        if let model { args += ["--model", model] }
        return args
    }

    package static func prompt(_ text: String) -> String {
        jsonText(["type": "user", "message": ["role": "user", "content": [["type": "text", "text": text]]]]) + "\n"
    }

    /// Spool events for one line of Claude's stream-json output.
    package static func events(_ message: [String: Any]) -> [[String: Any]] {
        switch message["type"] as? String {
        case "system" where message["subtype"] as? String == "init":
            var event: [String: Any] = ["type": "started", "session": message["session_id"] as? String ?? ""]
            if let source = message["apiKeySource"] as? String { event["reported"] = source }
            if let version = message["claude_code_version"] as? String { event["version"] = version }
            if let model = message["model"] as? String { event["model"] = model }
            if let mode = message["permissionMode"] as? String { event["mode"] = mode }
            return [event]
        case "rate_limit_event":
            let info = message["rate_limit_info"] as? [String: Any] ?? message
            // Current Claude Code reports every window under unifiedWindows, with utilization; older ones only the binding window.
            var windows: [[String: Any]] = []
            for (name, value) in (info["unifiedWindows"] as? [String: Any] ?? [:]).sorted(by: { $0.key < $1.key }) {
                guard var window = value as? [String: Any] else { continue }
                window["rateLimitType"] = name
                if let parsed = limit(window) { windows.append(parsed) }
            }
            if windows.isEmpty, let parsed = limit(info) { windows = [parsed] }
            return windows.isEmpty ? [] : [["type": "limit", "source": "claude rate_limit_event", "windows": windows]]
        case "result":
            let text = message["result"] as? String ?? ""
            let error = message["is_error"] as? Bool ?? false
            var event: [String: Any] = ["type": "turn", "status": error ? "failed" : "completed", "subtype": message["subtype"] as? String ?? "",
                                        "session": message["session_id"] as? String ?? ""]
            if let denials = message["permission_denials"] as? [Any], !denials.isEmpty { event["denials"] = denials }
            if let cost = message["total_cost_usd"] { event["cost"] = cost }
            if error { event["error"] = String(text.prefix(2000)) }
            if error, limitText(text) { event["limited"] = true }
            return [event]
        default:
            return []
        }
    }

    /// Claude's rate limit info, from stream-json or the statusline.
    package static func limit(_ info: [String: Any]) -> [String: Any]? {
        guard let kind = info["rateLimitType"] as? String ?? info["type"] as? String else { return nil }
        let window = kind.hasPrefix("five") ? "five-hour" : kind.hasPrefix("seven") ? "weekly" : kind
        var out: [String: Any] = ["window": window]
        switch info["status"] as? String {
        case "allowed": out["state"] = "available"
        case "allowed_warning": out["state"] = "warning"
        case "rejected": out["state"] = "exhausted"
        default: out["state"] = "unknown"
        }
        if let used = (info["utilization"] as? NSNumber)?.doubleValue { out["used"] = used <= 1 ? used * 100 : used }
        if let reset = (info["resetsAt"] as? NSNumber)?.doubleValue { out["resetsAt"] = reset }
        return out
    }

    /// The statusline input's `rate_limits`, as a Claude session reports them.
    package static func statusline(_ input: [String: Any]) -> [[String: Any]] {
        guard let limits = input["rate_limits"] as? [String: Any] else { return [] }
        return limits.compactMap { key, value -> [String: Any]? in
            guard let window = value as? [String: Any] else { return nil }
            let used = (window["used_percentage"] as? NSNumber)?.doubleValue
            var out: [String: Any] = ["window": key.hasPrefix("five") ? "five-hour" : key.hasPrefix("seven") ? "weekly" : key,
                                      "state": (used ?? 0) >= 100 ? "exhausted" : "available"]
            if let used { out["used"] = used }
            if let reset = (window["resets_at"] as? NSNumber)?.doubleValue { out["resetsAt"] = reset }
            return out
        }
    }

    static func limitText(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.contains("limit") && (lower.contains("usage") || lower.contains("rate") || lower.contains("reset"))
    }

    /// Where Claude Code keeps a session's transcript.
    package static func transcript(folder: String, cwd: String, session: String) -> String {
        folder + "/projects/" + String(cwd.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" }) + "/\(session).jsonl"
    }
}

package enum CodexWire {
    package static func request(_ id: Int, _ method: String, _ params: [String: Any]) -> String {
        jsonText(["id": id, "method": method, "params": params]) + "\n"
    }

    package static func initialize(_ id: Int) -> String {
        request(id, "initialize", ["clientInfo": ["name": "halcyon", "title": "Halcyon", "version": "1"]])
    }

    package static func notification(_ method: String, _ params: [String: Any] = [:]) -> String {
        jsonText(["method": method, "params": params]) + "\n"
    }

    package static func reply(_ id: Any, _ result: [String: Any]) -> String {
        jsonText(["id": id, "result": result]) + "\n"
    }

    package static func approval(_ answer: String) -> String {
        switch answer {
        case "accept": "accept"
        case "accept-for-session": "acceptForSession"
        default: "decline"
        }
    }

    /// Windows from a rate limit snapshot.
    package static func limits(_ snapshot: [String: Any]) -> [[String: Any]] {
        let reached = snapshot["rateLimitReachedType"] as? String
        return ["primary", "secondary"].compactMap { key -> [String: Any]? in
            guard let window = snapshot[key] as? [String: Any], let used = (window["usedPercent"] as? NSNumber)?.doubleValue else { return nil }
            var out: [String: Any] = ["window": Window.name(minutes: (window["windowDurationMins"] as? NSNumber)?.doubleValue), "used": used,
                                      "state": used >= 100 || (reached != nil && used >= 95) ? "exhausted" : "available"]
            if let reset = (window["resetsAt"] as? NSNumber)?.doubleValue { out["resetsAt"] = reset }
            return out
        }
    }
}

/// Request and reply framing for halcyond's socket: a hello line, then newline-delimited JSON-RPC.
package enum Wire {
    package static let magic = "halcyon-operations"
    package static let version = 1
    package static let frameLimit = 8 << 20

    package static func socket(_ settings: URL) -> URL { settings.appending(path: "halcyond.sock") }
}

package struct WireError: Error, CustomStringConvertible {
    package let description: String
}

/// A blocking client for the CLI and the Mac UI.
package final class WireClient {
    private let fd: Int32
    private var buffer = Data()
    package private(set) var hello: [String: Any] = [:]

    package init(socket path: URL, timeout: Int = 30) throws {
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        self.fd = fd
        guard fd >= 0 else { throw WireError(description: "no socket") }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { throw WireError(description: "socket path too long") }
        withUnsafeMutableBytes(of: &address.sun_path) { raw in raw.copyBytes(from: bytes) }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var limit = timeval(tv_sec: timeout, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard connected == 0 else { throw WireError(description: "halcyond is not running (\(path.path))") }
        let first = try line()
        guard first["magic"] as? String == Wire.magic, let max = first["max"] as? Int, max >= Wire.version else {
            throw WireError(description: "halcyond speaks an incompatible protocol")
        }
        hello = first
    }

    deinit { close(fd) }

    package func call(_ method: String, _ params: [String: Any] = [:]) throws -> [String: Any] {
        let text = jsonText(["id": 1, "method": method, "params": params]) + "\n"
        try send(text)
        let reply = try line()
        if let error = reply["error"] as? [String: Any] { throw WireError(description: error["message"] as? String ?? "error") }
        return reply["result"] as? [String: Any] ?? [:]
    }

    package func send(_ text: String) throws {
        var data = Data(text.utf8)
        while !data.isEmpty {
            let written = data.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
            guard written > 0 else { throw WireError(description: "halcyond closed the connection") }
            data.removeFirst(written)
        }
    }

    private func line() throws -> [String: Any] {
        while true {
            if let end = buffer.firstIndex(of: 10) {
                let line = buffer[buffer.startIndex..<end]
                buffer.removeSubrange(buffer.startIndex...end)
                guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { throw WireError(description: "bad reply") }
                return object
            }
            guard buffer.count < Wire.frameLimit else { throw WireError(description: "reply too large") }
            var chunk = [UInt8](repeating: 0, count: 65536)
            let count = read(fd, &chunk, chunk.count)
            guard count > 0 else { throw WireError(description: count == 0 ? "halcyond closed the connection" : "halcyond did not answer") }
            buffer.append(contentsOf: chunk[0..<count])
        }
    }
}
