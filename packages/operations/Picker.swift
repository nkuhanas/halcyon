import Foundation

/// The lists behind `halcyon open`: which machine, when there are others, which scope, then what to open in it.
package enum Picker {
    package struct Choice: Equatable, Sendable {
        package let key: String
        package let columns: [String]
    }

    package struct Scope {
        package let path, name, context, branch: String
        package init(path: String, name: String, context: String, branch: String) {
            (self.path, self.name, self.context, self.branch) = (path, name, context, branch)
        }
    }

    /// Keys of the second list: `account:<id>`, `shell`, `ssh:<host>`, and `ssh:` to type a host.
    package static let shell = "shell", account = "account:", ssh = "ssh:"
    /// This machine's key in the first list. The others' keys are their SSH hosts, which never start with a dot.
    package static let here = "."

    private static func text(_ value: Any?) -> String { value as? String ?? "" }
    private static func time(_ session: [String: Any]) -> Double { (session["started_at"] as? NSNumber)?.doubleValue ?? 0 }
    private static func name(_ session: [String: Any]) -> String { session["account"] as? String ?? session["host"] as? String ?? text(session["agent"]) }

    package static func live(_ sessions: [[String: Any]], in scope: String) -> [[String: Any]] {
        sessions.filter { text($0["state"]) == "live" && text($0["scope"]) == scope }.sorted { time($0) < time($1) }
    }

    /// This machine first, so Enter alone goes on to its scopes.
    package static func machines(_ name: String, _ others: [String]) -> [Choice] {
        [Choice(key: here, columns: [name, "this machine"])] + others.map { Choice(key: $0, columns: [$0, "ssh"]) }
    }

    /// Scopes with their open tabs. The one holding `directory` comes first, then open ones, then the most recently used.
    package static func scopes(_ scopes: [Scope], sessions: [[String: Any]], directory: String) -> [Choice] {
        let rows = scopes.map { scope in
            let open = live(sessions, in: scope.path), waiting = open.contains { $0["waiting"] as? Bool == true }
            let tabs = open.isEmpty ? "" : open.map(name).joined(separator: ", ") + (waiting ? " · waiting for you" : "")
            return (here: directory == scope.path || directory.hasPrefix(scope.path + "/"), live: !open.isEmpty,
                    used: sessions.filter { text($0["scope"]) == scope.path }.map(time).max() ?? 0,
                    choice: Choice(key: scope.path, columns: [open.isEmpty ? " " : "●", scope.name, scope.context, scope.branch, tabs]))
        }
        return rows.sorted {
            if $0.here != $1.here { return $0.here }
            if $0.live != $1.live { return $0.live }
            return $0.used != $1.used ? $0.used > $1.used : $0.choice.columns[1] < $1.choice.columns[1]
        }.map(\.choice)
    }

    /// The Context's accounts, a shell and SSH hosts, with the one this scope opened last on top.
    package static func tabs(accounts: [[String: Any]], identities: [String: String], limits: [[String: Any]], hosts: [String],
                             sessions: [[String: Any]], scope: String) -> [Choice] {
        var rows = accounts.compactMap { account -> Choice? in
            guard let id = account["id"] as? String else { return nil }
            let used = limits.filter { $0["account"] as? String == id && $0["stale"] as? Bool == false }.compactMap { limit -> String? in
                guard let window = limit["window"] as? String else { return nil }
                if limit["state"] as? String == "exhausted" { return "\(window) limit reached" }
                return (limit["used"] as? NSNumber).map { "\(window) \(Int($0.doubleValue))% used" }
            }
            return Choice(key: self.account + id, columns: [text(account["vendor"]), id, identities[id] ?? "sign-in unknown", used.joined(separator: ", ")])
        }
        rows.append(Choice(key: shell, columns: [shell, "", "", ""]))
        var recent: [String] = []
        for host in sessions.sorted(by: { time($0) > time($1) }).compactMap({ $0["host"] as? String }) + hosts where !recent.contains(host) { recent.append(host) }
        rows += recent.map { Choice(key: ssh + $0, columns: ["ssh", $0, "", ""]) }
        rows.append(Choice(key: ssh, columns: ["ssh", "another machine…", "", ""]))
        let last = sessions.filter { text($0["scope"]) == scope }.max { time($0) < time($1) }.map { session in
            (session["account"] as? String).map { self.account + $0 } ?? (session["host"] as? String).map { ssh + $0 } ?? text(session["agent"])
        }
        return rows.filter { $0.key == last } + rows.filter { $0.key != last }
    }

    /// One line per choice: the key, a tab, then aligned columns.
    package static func menu(_ choices: [Choice]) -> String {
        let clean = choices.map { ($0.key, $0.columns.map { $0.replacingOccurrences(of: "[\\t\\n]", with: " ", options: .regularExpression) }) }
        let widths = (clean.first?.1 ?? []).indices.map { column in clean.map { $0.1[column].count }.max() ?? 0 }
        return clean.map { key, columns in
            key + "\t" + zip(columns, widths).map { $0.padding(toLength: $1, withPad: " ", startingAt: 0) }.joined(separator: "  ")
        }.joined(separator: "\n") + "\n"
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
