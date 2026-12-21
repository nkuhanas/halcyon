import Foundation

/// The screen behind `hal`: machines, the scopes of this one, and what is open in the chosen scope.
/// Keys go in and lines come out, so it runs without a terminal. Colours are the terminal's own 16, which `hal` sets to the
/// desktop theme on the Mac. Another machine's `hal`, shown in the same window, therefore looks the same.
package struct Home {
    package enum Key: Equatable, Sendable { case up, down, left, right, enter, escape, backspace, interrupt, text(Character) }

    package enum Action: Equatable, Sendable {
        case quit
        /// Another machine's own `hal`.
        case machine(String)
        case show(group: String, window: String?)
        /// A new tab: a scope's path and one of `Picker.tabs`' keys.
        case open(scope: String, choice: String)
        case close(session: String)
    }

    /// What this machine's halcyond and folders say now.
    package struct State {
        package var scopes: [Picker.Scope] = [], sessions: [[String: Any]] = [], limits: [[String: Any]] = []
        /// Each Context's accounts, and who is signed in by `context/account`.
        package var accounts: [String: [[String: Any]]] = [:], identities: [String: String] = [:]
        package var hosts: [String] = []
        package var problem: String?
        package init() {}
    }

    private enum Column: Int { case machines, scopes, items }
    private enum Prompt: Equatable { case find, host, close(id: String, name: String) }
    private enum Style: String { case plain = "39", strong = "1;39", quiet = "37", faint = "90", good = "32", accent = "34", warn = "33", bad = "31" }
    private typealias Span = (text: String, style: Style)
    private struct Row {
        let key: String, left: [Span], right: [Span]
        var heading: String?
    }

    private let name: String, others: [String], directory: String
    /// Set when the screen only offers a new tab in one scope, over the tab that asked.
    private let only: String?
    private var state: State?
    /// Why the last answer is missing. What was known before it stays, so a key never lands on an emptied list.
    private var problem: String?
    private var order: [String] = []
    private var focus: Column
    private var chosen: [Column: String] = [:]
    private var prompt: Prompt?, typed = "", filter = ""
    /// One line about the last thing that went wrong, until the next key.
    package var notice: String?

    package init(machine: String, others: [String], directory: String, scope: String? = nil, only: Bool = false) {
        (name, self.others, self.directory, self.only) = (machine, only ? [] : others, directory, only ? scope : nil)
        focus = scope != nil ? .items : self.others.isEmpty ? .scopes : .machines
        chosen[.scopes] = scope
    }

    /// Scopes keep the order they first had, so nothing moves under the cursor.
    package mutating func update(_ next: State) {
        problem = next.problem
        guard next.problem == nil || state == nil || state?.problem != nil else { return }
        let paths = Set(next.scopes.map(\.path))
        order = order.filter(paths.contains)
        order += Picker.scopes(next.scopes, sessions: next.sessions, directory: directory).map(\.path).filter { !order.contains($0) }
        state = next
    }

    // MARK: Rows

    private func text(_ value: Any?) -> String { value as? String ?? "" }

    private var here: Bool { chosen[.machines] ?? Picker.here == Picker.here }

    private var scope: Picker.Scope? {
        guard here, let key = selected(.scopes)?.key else { return nil }
        return state?.scopes.first { $0.path == key }
    }

    private func rows(_ column: Column) -> [Row] {
        let all: [Row] = switch column {
        case .machines: [Row(key: Picker.here, left: [(name, .plain)], right: [])] + others.map { Row(key: $0, left: [($0, .plain)], right: []) }
        case .scopes: here ? scopeRows : []
        case .items: scope.map(itemRows) ?? []
        }
        guard column == focus, !filter.isEmpty else { return all }
        return all.filter { $0.left.map(\.text).joined().localizedCaseInsensitiveContains(filter) }
    }

    private var scopeRows: [Row] {
        guard let state else { return [] }
        return order.compactMap { path in
            guard let scope = state.scopes.first(where: { $0.path == path }) else { return nil }
            let open = Picker.live(state.sessions, in: path), waiting = open.contains { $0["waiting"] as? Bool == true }
            return Row(key: path, left: [(scope.name, .plain)], right: open.isEmpty ? [] : [("● \(open.count)", waiting ? .warn : .good)])
        }
    }

    private func itemRows(_ scope: Picker.Scope) -> [Row] {
        guard let state else { return [] }
        let live = only == nil ? Picker.live(state.sessions, in: scope.path) : []
        var rows = live.enumerated().map { index, session in
            let status: Span = session["waiting"] as? Bool == true ? ("waiting for you", .warn)
                : session["attached"] as? Bool == true ? ("on screen", .good) : (Self.age(session["started_at"]), .faint)
            return Row(key: "tab:" + text(session["id"]), left: [("\(index + 1)  ", .faint), (Picker.name(session), .plain)], right: [status])
        }
        let known = state.identities.reduce(into: [String: String]()) { out, entry in
            if entry.key.hasPrefix(scope.context + "/") { out[String(entry.key.dropFirst(scope.context.count + 1))] = entry.value }
        }
        let choices = Picker.tabs(accounts: state.accounts[scope.context] ?? [], identities: known,
                                  limits: state.limits.filter { $0["context"] as? String == scope.context },
                                  hosts: state.hosts, sessions: state.sessions, scope: scope.path)
        let width = choices.map(\.name.count).max() ?? 0
        rows += choices.map { choice in
            Row(key: choice.key, left: [("+  ", .faint), (choice.name.padding(toLength: width + 2, withPad: " ", startingAt: 0), .plain), (choice.detail, .faint)],
                right: [(choice.usage, choice.usage.contains("reached") ? .bad : .quiet)])
        }
        if !live.isEmpty { rows[0].heading = "open" }
        if only == nil, rows.count > live.count { rows[live.count].heading = "new" }
        return rows
    }

    private static func age(_ value: Any?) -> String {
        guard let started = (value as? NSNumber)?.doubleValue else { return "" }
        let minutes = Int(Date().timeIntervalSince1970 - started) / 60
        return minutes < 1 ? "just now" : minutes < 60 ? "\(minutes)m" : minutes < 1440 ? "\(minutes / 60)h" : "\(minutes / 1440)d"
    }

    /// The chosen row, or where a column starts: a tab that waits, then the newest tab, then what this scope used last.
    private func selected(_ column: Column) -> Row? {
        let rows = rows(column)
        if let row = rows.first(where: { $0.key == chosen[column] }) { return row }
        guard column == .items, let state, let scope else { return rows.first }
        let live = Picker.live(state.sessions, in: scope.path)
        let best = live.first { $0["waiting"] as? Bool == true } ?? live.last
        return rows.first { $0.key == best.map { "tab:" + text($0["id"]) } } ?? rows.first
    }

    // MARK: Keys

    /// Keys in one read from a terminal. Sequences this screen has no use for are dropped.
    package static func keys(_ text: String) -> [Key] {
        var out: [Key] = [], rest = Substring(text).unicodeScalars
        while let first = rest.popFirst() {
            switch first {
            case "\u{1b}":
                guard let kind = rest.first, kind == "[" || kind == "O" else { out.append(.escape); continue }
                rest.removeFirst()
                while let next = rest.popFirst() {
                    guard ("@"..."~").contains(next) else { continue }
                    let arrows: [Unicode.Scalar: Key] = ["A": .up, "B": .down, "C": .right, "D": .left]
                    if let key = arrows[next] { out.append(key) }
                    break
                }
            case "\r", "\n": out.append(.enter)
            case "\u{7f}", "\u{8}": out.append(.backspace)
            case "\u{3}": out.append(.interrupt)
            case _ where first.properties.generalCategory == .control: break
            default: out.append(.text(Character(first)))
            }
        }
        return out
    }

    package mutating func press(_ key: Key) -> Action? {
        notice = nil
        if key == .interrupt { return .quit }
        if let prompt { return answer(prompt, key) }
        switch key {
        case .up, .text("k"): move(-1)
        case .down, .text("j"): move(1)
        case .left, .text("h"): back()
        case .escape:
            if !filter.isEmpty { filter = "" } else if only != nil { return .quit } else { back() }
        // Only Enter connects to another machine: that can ask for a fingerprint.
        case .right, .text("l"): if focus != .items, here { enter(Column(rawValue: focus.rawValue + 1)!) }
        case .enter: return act()
        case .text("/"): (prompt, typed) = (.find, "")
        case .text("n"):
            if only == nil, let scope, let row = itemRows(scope).first(where: { !$0.key.hasPrefix("tab:") }) { enter(.items); chosen[.items] = row.key }
        case .text("x"):
            if focus == .items, let id = tab(selected(.items)), let session = state?.sessions.first(where: { text($0["id"]) == id }) {
                prompt = .close(id: id, name: Picker.name(session))
            }
        case .text("q"): return .quit
        case .text(let digit):
            guard only == nil, let number = digit.wholeNumberValue, let state, let scope else { return nil }
            let live = Picker.live(state.sessions, in: scope.path)
            if live.indices.contains(number - 1) { return show(live[number - 1]) }
        case .backspace, .interrupt: break
        }
        return nil
    }

    private func tab(_ row: Row?) -> String? { row.flatMap { $0.key.hasPrefix("tab:") ? String($0.key.dropFirst(4)) : nil } }

    private func show(_ session: [String: Any]) -> Action { .show(group: text(session["tmux"]), window: session["window"] as? String) }

    private mutating func enter(_ column: Column) {
        // A filter belongs to its column. What it led to stays chosen.
        if let row = selected(focus) { chosen[focus] = row.key }
        guard !rows(column).isEmpty || column == .scopes else { return }
        (focus, filter) = (column, "")
    }

    private mutating func back() {
        guard only == nil, let column = Column(rawValue: focus.rawValue - 1), column != .machines || !others.isEmpty else { return }
        (focus, filter) = (column, "")
    }

    private mutating func move(_ step: Int) {
        let rows = rows(focus)
        guard !rows.isEmpty else { return }
        let at = rows.firstIndex { $0.key == selected(focus)?.key } ?? 0
        chosen[focus] = rows[max(0, min(rows.count - 1, at + step))].key
        if focus != .items { chosen[.items] = nil }
        if focus == .machines { chosen[.scopes] = nil }
    }

    private mutating func act() -> Action? {
        guard let row = selected(focus) else { return nil }
        chosen[focus] = row.key
        switch focus {
        case .machines:
            if row.key != Picker.here { return .machine(row.key) }
            enter(.scopes)
        case .scopes: enter(.items)
        case .items:
            if let id = tab(row) { return state?.sessions.first { text($0["id"]) == id }.map(show) }
            if row.key == Picker.ssh { (prompt, typed) = (.host, ""); return nil }
            return open(row.key)
        }
        return nil
    }

    private mutating func open(_ choice: String) -> Action? {
        guard let scope else { return nil }
        // Back here, the cursor belongs on the new tab.
        (chosen[.items], filter) = (nil, "")
        return .open(scope: scope.path, choice: choice)
    }

    private mutating func answer(_ prompt: Prompt, _ key: Key) -> Action? {
        if case .close(let id, _) = prompt {
            self.prompt = nil
            guard key == .text("y") else { return nil }
            chosen[.items] = nil
            return .close(session: id)
        }
        switch key {
        case .escape: (self.prompt, typed, filter) = (nil, "", "")
        case .text(let character): typed.append(character)
        case .backspace: _ = typed.popLast()
        case .up where prompt == .find: move(-1)
        case .down where prompt == .find: move(1)
        case .enter:
            self.prompt = nil
            if prompt == .find { return act() }
            guard Picker.host(typed) else { notice = "\(typed.isEmpty ? "that" : typed) is not an SSH host"; return nil }
            return open(Picker.ssh + typed)
        default: break
        }
        if prompt == .find, self.prompt == .find { filter = typed }
        return nil
    }

    // MARK: Drawing

    /// `height` lines of exactly `width` columns.
    /// shortcut: every character counts as one column, so wide scripts in a name shift its border. Measure widths if one appears.
    package func draw(width: Int, height: Int) -> [String] {
        guard width >= 24, height >= 6 else { return Array(repeating: fit([], width), count: max(0, height)) }
        let body = height - 1
        let panels: [[String]]
        if only != nil {
            // The popup around it has its own border and title.
            panels = [list(rows(.items), selected(.items)?.key, focused: true, width, body)]
        } else {
            let longest = { (names: [String]) in names.map(\.count).max() ?? 0 }
            let first = others.isEmpty ? 0 : min(max(longest([name] + others) + 4, 16), 24)
            let second = min(max(longest(state?.scopes.map(\.name) ?? []) + 9, 26), 40)
            // Too narrow for all of them: only the column in use.
            let widths = width >= first + second + 30 ? [first, second, width - first - second] : (0..<3).map { $0 == focus.rawValue ? width : 0 }
            panels = [Column.machines, .scopes, .items].filter { widths[$0.rawValue] > 0 }.map { panel($0, widths[$0.rawValue], body) }
        }
        return (0..<body).map { row in panels.map { $0[row] }.joined() } + [footer(width)]
    }

    private func panel(_ column: Column, _ width: Int, _ height: Int) -> [String] {
        let focused = column == focus, edge = "\u{1b}[\((focused ? Style.accent : .faint).rawValue)m"
        let title: String = switch column {
        case .machines: "machines"
        case .scopes: others.isEmpty ? "\(name) · scopes" : "scopes"
        case .items: scope?.name ?? ""
        }
        let shown = title.isEmpty ? "" : " " + clip(title, width - 6) + " "
        let top = "\(edge)╭\u{1b}[\((focused ? Style.good : .quiet).rawValue);1m\(shown)\u{1b}[0m\(edge)" + String(repeating: "─", count: width - 2 - shown.count) + "╮"
        var above: [String] = [], inside = width - 2
        if column == .items, let scope { above = [fit([(" \(scope.context) · \(scope.branch)", .quiet)], inside), fit([], inside)] }
        if let message = message(column) { above.append(contentsOf: wrap(message.text, inside - 2).map { fit([(" " + $0, message.style)], inside) }) }
        above = Array(above.prefix(height - 2))
        inside = max(0, height - 2 - above.count)
        let lines = above + list(rows(column), selected(column)?.key, focused: focused, width - 2, inside)
        return [top] + lines.map { "\(edge)│\u{1b}[0m\($0)\(edge)│\u{1b}[0m" } + ["\(edge)╰" + String(repeating: "─", count: width - 2) + "╯\u{1b}[0m"]
    }

    private func message(_ column: Column) -> Span? {
        switch column {
        case .machines: return nil
        case .scopes:
            if !here { return ("Enter opens \(chosen[.machines] ?? "")", .faint) }
            guard let state else { return ("Reading…", .faint) }
            if let problem = state.problem { return (problem, .bad) }
            return state.scopes.isEmpty ? ("No scope belongs to a Context yet. See halcyon scope assign", .faint) : rows(column).isEmpty ? ("Nothing matches", .faint) : nil
        case .items: return scope != nil && rows(column).isEmpty ? ("Nothing matches", .faint) : nil
        }
    }

    /// Rows with their headings, scrolled so the chosen one shows.
    private func list(_ rows: [Row], _ selected: String?, focused: Bool, _ width: Int, _ height: Int) -> [String] {
        var lines: [String] = [], at = 0
        for row in rows {
            if let heading = row.heading {
                if !lines.isEmpty { lines.append(fit([], width)) }
                lines.append(fit([(" " + heading, .faint)], width))
            }
            if row.key == selected { at = lines.count }
            // Right-hand text gives way first.
            let left = [(" ", .plain)] + row.left, used = left.map(\.text.count).reduce(0, +), right = row.right.map(\.text.count).reduce(0, +)
            let gap = width - 1 - used - right
            let spans: [Span] = gap >= 1 ? left + [(String(repeating: " ", count: gap), .plain)] + row.right : left
            lines.append(fit(spans, width, over: row.key == selected ? (focused ? "1;7;32" : "40") : nil))
        }
        let from = max(0, min(at - height / 2, lines.count - height))
        lines = Array(lines.dropFirst(from).prefix(height))
        return lines + Array(repeating: fit([], width), count: height - lines.count)
    }

    private func footer(_ width: Int) -> String {
        if let notice { return fit([(" " + notice, .bad)], width) }
        switch prompt {
        case .find: return fit([(" find ", .accent), (typed + "▏", .strong)], width)
        case .host: return fit([(" ssh ", .accent), (typed + "▏", .strong)], width)
        case .close(_, let name): return fit([(" Close \(name)? This ends it. ", .warn), ("y", .strong), (" yes   any other key keeps it", .faint)], width)
        case nil: if let problem, state?.problem == nil { return fit([(" " + problem, .bad)], width) }
        }
        var hints = [("↵", focus == .items || !here ? "open" : "choose"), ("/", "find")]
        if only == nil {
            hints.insert(("←→", "move"), at: 0)
            hints += [("n", "new")] + (tab(focus == .items ? selected(.items) : nil) != nil ? [("x", "close")] : []) + [("q", "quit")]
        } else {
            hints.append(("esc", "back"))
        }
        return fit(hints.flatMap { [(" \($0.0)", .quiet), (" \($0.1)  ", .faint)] }, width)
    }

    /// Exactly `width` columns. `over` is one look for the whole line, for the chosen row.
    private func fit(_ spans: [Span], _ width: Int, over: String? = nil) -> String {
        var left = max(0, width), out = over.map { "\u{1b}[\($0)m" } ?? ""
        for span in spans where left > 0 {
            let shown = clip(span.text, left)
            left -= shown.count
            out += over == nil ? "\u{1b}[\(span.style.rawValue)m\(shown)\u{1b}[0m" : shown
        }
        return out + String(repeating: " ", count: left) + (over == nil ? "" : "\u{1b}[0m")
    }

    /// Names come from folders, branches and vendors, so nothing in them may reach the terminal as a command.
    private func clip(_ text: String, _ width: Int) -> String {
        let clean = String(String.UnicodeScalarView(text.unicodeScalars.map { [.control, .format].contains($0.properties.generalCategory) ? " " : $0 }))
        return clean.count <= width ? clean : String(clean.prefix(max(0, width - 1))) + (width > 0 ? "…" : "")
    }

    private func wrap(_ text: String, _ width: Int) -> [String] {
        text.split(separator: " ").reduce(into: [String]()) { lines, word in
            if let last = lines.last, last.count + 1 + word.count <= width { lines[lines.count - 1] = last + " " + word } else { lines.append(String(word)) }
        }
    }
}
