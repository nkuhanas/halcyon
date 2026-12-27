import Foundation

/// What `hal` offers: scopes in a useful order, and the tabs a scope can open.
package enum Picker {
    /// Something to open in a scope.
    package struct Choice: Equatable, Sendable {
        package let key, name: String
        /// Who is signed in.
        package var detail = ""
        package var limits: [Limit] = []
    }

    /// How much of one of an account's windows is used, in percent. None when its limit is reached.
    package struct Limit: Equatable, Sendable {
        package let window: String, used: Int?
    }

    package struct Scope: Sendable {
        package let path, name, context, branch: String
        package init(path: String, name: String, context: String, branch: String) {
            (self.path, self.name, self.context, self.branch) = (path, name, context, branch)
        }
    }

    /// Keys of what a scope can open: `account:<id>`, `shell`, `ssh:<host>`, `ssh:` to type a host, and `delta:<file>`.
    package static let shell = "shell", account = "account:", ssh = "ssh:", delta = "delta:"
    /// The agent of a tab that shows deltas in nvim.
    package static let deltas = "deltas"
    /// This machine's key. The others' keys are their SSH hosts, which never start with a dot.
    package static let here = "."

    private static func text(_ value: Any?) -> String { value as? String ?? "" }
    private static func time(_ session: [String: Any]) -> Double { (session["started_at"] as? NSNumber)?.doubleValue ?? 0 }
    package static func name(_ session: [String: Any]) -> String { session["account"] as? String ?? session["host"] as? String ?? text(session["agent"]) }

    package static func live(_ sessions: [[String: Any]], in scope: String) -> [[String: Any]] {
        sessions.filter { text($0["state"]) == "live" && text($0["scope"]) == scope }.sorted { time($0) < time($1) }
    }

    /// The scope holding `directory` comes first, then those with open tabs, then the most recently used.
    package static func scopes(_ scopes: [Scope], sessions: [[String: Any]], directory: String) -> [Scope] {
        let rows = scopes.map { scope in
            (here: directory == scope.path || directory.hasPrefix(scope.path + "/"), live: !live(sessions, in: scope.path).isEmpty,
             used: sessions.filter { text($0["scope"]) == scope.path }.map(time).max() ?? 0, scope: scope)
        }
        return rows.sorted {
            if $0.here != $1.here { return $0.here }
            if $0.live != $1.live { return $0.live }
            return $0.used != $1.used ? $0.used > $1.used : $0.scope.name < $1.scope.name
        }.map(\.scope)
    }

    /// The Context's accounts, a shell and SSH hosts, with the one this scope opened last on top.
    package static func tabs(accounts: [[String: Any]], identities: [String: String], limits: [[String: Any]], hosts: [String],
                             sessions: [[String: Any]], scope: String) -> [Choice] {
        var rows = accounts.compactMap { account -> Choice? in
            guard let id = account["id"] as? String else { return nil }
            let used = limits.filter { $0["account"] as? String == id && $0["stale"] as? Bool == false }.compactMap { limit -> Limit? in
                guard let window = limit["window"] as? String else { return nil }
                if limit["state"] as? String == "exhausted" { return Limit(window: window, used: nil) }
                return (limit["used"] as? NSNumber).map { Limit(window: window, used: Int($0.doubleValue)) }
            }
            let vendor = text(account["vendor"])
            return Choice(key: self.account + id, name: id.contains(vendor) ? id : "\(id) (\(vendor))",
                          detail: identities[id] ?? "sign-in unknown", limits: used)
        }
        rows.append(Choice(key: shell, name: shell))
        var recent: [String] = []
        for host in sessions.sorted(by: { time($0) > time($1) }).compactMap({ $0["host"] as? String }) + hosts where !recent.contains(host) { recent.append(host) }
        rows += recent.map { Choice(key: ssh + $0, name: "ssh " + $0) }
        rows.append(Choice(key: ssh, name: "ssh another host…"))
        let last = sessions.filter { text($0["scope"]) == scope && text($0["agent"]) != deltas }.max { time($0) < time($1) }.map { session in
            (session["account"] as? String).map { self.account + $0 } ?? (session["host"] as? String).map { ssh + $0 } ?? text(session["agent"])
        }
        return rows.filter { $0.key == last } + rows.filter { $0.key != last }
    }

    /// An SSH destination: `box`, `me@box` or an address. Never an option.
    package static func host(_ text: String) -> Bool {
        text.count <= 255 && text.range(of: "^[A-Za-z0-9_][A-Za-z0-9_.:@%-]*$", options: .regularExpression) != nil
    }

    /// Hosts and Include patterns named in one SSH config file. Patterns with wildcards are not hosts.
    package static func ssh(config: String) -> (hosts: [String], includes: [String]) {
        var hosts: [String] = [], includes: [String] = []
        for line in config.split(separator: "\n") {
            let words = line.split { $0 == " " || $0 == "\t" || $0 == "=" }.map { $0.trimmingCharacters(in: ["\""]) }
            switch words.first?.lowercased() {
            case "host": hosts += words.dropFirst().filter(host)
            case "include": includes += words.dropFirst()
            default: break
            }
        }
        return (hosts, includes)
    }
}
