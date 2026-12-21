import Foundation

/// The two lists behind `halcyon open` when no scope is named: what to open, then which account.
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

    package static let shell = "shell"

    /// Live sessions and scopes. The scope holding `directory` comes first, then live sessions, then the most recently used.
    package static func openings(scopes: [Scope], sessions: [[String: Any]], directory: String, now: Double) -> [Choice] {
        func text(_ value: Any?) -> String { value as? String ?? "" }
        func time(_ session: [String: Any]) -> Double { (session["started_at"] as? NSNumber)?.doubleValue ?? 0 }
        func here(_ path: String) -> Bool { directory == path || directory.hasPrefix(path + "/") }
        var rows: [(here: Bool, live: Bool, used: Double, choice: Choice)] = []
        for session in sessions where text(session["state"]) == "live" {
            let path = text(session["scope"]), minutes = max(0, Int(now - time(session)) / 60)
            let state = session["waiting"] as? Bool == true ? "waiting for you" : session["attached"] as? Bool == true ? "open elsewhere" : "running"
            rows.append((here(path), true, time(session), Choice(key: text(session["id"]), columns: [
                "●", URL(filePath: path).lastPathComponent, session["account"] as? String ?? text(session["agent"]),
                "\(state), started \(minutes < 60 ? "\(minutes)m" : minutes < 1440 ? "\(minutes / 60)h" : "\(minutes / 1440)d") ago"])))
        }
        for scope in scopes {
            let used = sessions.filter { text($0["scope"]) == scope.path }.map(time).max() ?? 0
            rows.append((here(scope.path), false, used, Choice(key: scope.path, columns: [" ", scope.name, scope.context, scope.branch])))
        }
        return rows.sorted {
            if $0.here != $1.here { return $0.here }
            if $0.live != $1.live { return $0.live }
            return $0.used != $1.used ? $0.used > $1.used : $0.choice.columns[1] < $1.choice.columns[1]
        }.map(\.choice)
    }

    /// The Context's accounts and a plain shell, with the one this scope used last on top.
    package static func accounts(_ accounts: [[String: Any]], identities: [String: String], limits: [[String: Any]],
                                 sessions: [[String: Any]], scope: String) -> [Choice] {
        let last = sessions.filter { $0["scope"] as? String == scope }
            .max { (($0["started_at"] as? NSNumber)?.doubleValue ?? 0) < (($1["started_at"] as? NSNumber)?.doubleValue ?? 0) }
            .map { $0["account"] as? String ?? shell }
        let rows = accounts.compactMap { account -> Choice? in
            guard let id = account["id"] as? String else { return nil }
            let used = limits.filter { $0["account"] as? String == id && $0["stale"] as? Bool == false }.compactMap { limit -> String? in
                guard let window = limit["window"] as? String else { return nil }
                if limit["state"] as? String == "exhausted" { return "\(window) limit reached" }
                return (limit["used"] as? NSNumber).map { "\(window) \(Int($0.doubleValue))% used" }
            }
            return Choice(key: id, columns: [id, account["vendor"] as? String ?? "", identities[id] ?? "sign-in unknown", used.joined(separator: ", ")])
        } + [Choice(key: shell, columns: [shell, "", "no agent", ""])]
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
}
