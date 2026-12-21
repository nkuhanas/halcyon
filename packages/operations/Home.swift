import Foundation
import Scopes

/// The screen behind `hal`: machines, the scopes of this one, and what is open in the chosen scope.
/// Tab shows this machine's Contexts instead: their accounts and scopes.
/// Keys go in and lines come out, so it runs without a terminal. Colours are the terminal's own 16, which `hal` sets to the
/// desktop theme on the Mac. Another machine's `hal`, shown in the same window, therefore looks the same.
package struct Home {
    package enum Key: Equatable, Sendable { case up, down, left, right, enter, escape, backspace, tab, interrupt, text(Character) }

    package enum Action: Equatable, Sendable {
        case quit
        /// Another machine's own `hal`.
        case machine(String)
        case show(group: String, window: String?)
        /// A new tab: a scope's path and one of `Picker.tabs`' keys.
        case open(scope: String, choice: String)
        case close(session: String)
        /// A folder made on the way to a new scope.
        case makeFolder(path: String)
        /// A new scope at `path`, which does not exist yet.
        case createScope(path: String, context: String)
        case createContext(id: String)
        case move(scope: String, context: String)
        case addAccount(context: String, vendor: String, id: String)
        /// The vendor's own sign-in for an account, in this terminal.
        case login(context: String, account: String)
    }

    /// What this machine's halcyond and folders say now.
    package struct State {
        package var scopes: [Picker.Scope] = [], sessions: [[String: Any]] = [], limits: [[String: Any]] = []
        /// Each Context's accounts, and who is signed in by `context/account`.
        package var accounts: [String: [[String: Any]]] = [:], identities: [String: String] = [:]
        package var hosts: [String] = []
        /// Every Context with the paths of its scopes, also a Context without any.
        package var contexts: [String: [String]] = [:]
        package var problem: String?
        package init() {}
    }

    private enum Column: Int { case machines, scopes, items }
    private enum Prompt: Equatable {
        case find, host, close(id: String, name: String)
        /// A name for something new.
        case folder, scope, context, account(vendor: String)
        /// A Context for a scope: a new one at `path`, or one that moves.
        case place(path: String, name: String, new: Bool)
    }
    private enum Style: String { case plain = "39", strong = "1;39", quiet = "37", faint = "90", good = "32", accent = "34", warn = "33", bad = "31", picked = "1;7;32" }
    /// Nerd Font icons, all from its Material Design set. Ghostty has them built in.
    private enum Icon {
        static let here = "\u{F0379}", machine = "\u{F048B}", folder = "\u{F024B}", newFolder = "\u{F0257}", plus = "\u{F0415}",
                   agent = "\u{F06A9}", shell = "\u{F018D}", ssh = "\u{F08C0}", context = "\u{F04F9}", branch = "\u{F062C}", key = "\u{F0237}"
    }
    /// Rows that make something rather than show it.
    private static let newScope = "+scope", newContext = "+context", newFolder = "+folder", scopeHere = "+here"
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
    private var prompt: Prompt?, typed = "", filter = "", pick = 0
    /// The middle column lists Contexts instead of scopes. What each view had chosen waits in `other`.
    private var contexts = false, other: [Column: String] = [:]
    /// The folder shown while the owner picks where a new scope goes, and its subfolders.
    private var browse: String?, listing: [String] = []
    /// One line about the last thing that went wrong, until the next key.
    package var notice: String?
    /// One line about what just worked, until the next key.
    private var said: String?
    /// The machine SSH is connecting to, while this screen waits for it.
    package var connecting: String?
    /// Subfolders of a folder. Tests give their own.
    package var folders: (String) -> [String] = Home.subfolders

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
        guard here, !contexts, browse == nil, let key = selected(.scopes)?.key else { return nil }
        return state?.scopes.first { $0.path == key }
    }

    /// The Context chosen in the Contexts view.
    private var context: String? {
        guard here, contexts, let key = selected(.scopes)?.key, key.hasPrefix("context:") else { return nil }
        return String(key.dropFirst(8))
    }

    private var contextIDs: [String] { state?.contexts.keys.sorted() ?? [] }

    private func rows(_ column: Column) -> [Row] {
        let all: [Row] = switch column {
        case .machines: [Row(key: Picker.here, left: [(Icon.here + " ", .quiet), (name, .plain)], right: [])]
            + others.map { Row(key: $0, left: [(Icon.machine + " ", .quiet), ($0, .plain)], right: []) }
        case .scopes: !here ? [] : browse != nil ? folderRows : contexts ? contextRows : scopeRows
        case .items: contexts ? context.map(contextItems) ?? [] : scope.map(itemRows) ?? []
        }
        guard column == focus, !filter.isEmpty else { return all }
        return all.filter { $0.left.map(\.text).joined().localizedCaseInsensitiveContains(filter) }
    }

    private var scopeRows: [Row] {
        guard let state else { return [] }
        return order.compactMap { path in
            guard let scope = state.scopes.first(where: { $0.path == path }) else { return nil }
            let open = Picker.live(state.sessions, in: path), waiting = open.contains { $0["waiting"] as? Bool == true }
            return Row(key: path, left: [(Icon.folder + " ", .faint), (scope.name, .plain)], right: open.isEmpty ? [] : [("● \(open.count)", waiting ? .warn : .good)])
        } + [Row(key: Self.newScope, left: [(Icon.plus + " ", .faint), ("new scope", .quiet)], right: [])]
    }

    private var contextRows: [Row] {
        guard let state else { return [] }
        return contextIDs.map { id in
            let count = state.scopes.filter { $0.context == id }.count
            return Row(key: "context:" + id, left: [(Icon.context + " ", .faint), (id, .plain)], right: [("\(count) scope\(count == 1 ? "" : "s")", .faint)])
        } + [Row(key: Self.newContext, left: [(Icon.plus + " ", .faint), ("new context", .quiet)], right: [])]
    }

    /// A Context's accounts, a way to add one per vendor, and its scopes, which Enter moves to another Context.
    private func contextItems(_ id: String) -> [Row] {
        guard let state else { return [] }
        var rows = (state.accounts[id] ?? []).compactMap { account -> Row? in
            guard let name = account["id"] as? String else { return nil }
            let known = state.identities["\(id)/\(name)"] ?? "sign-in unknown"
            return Row(key: "signin:" + name, left: [(Icon.agent + " ", .faint), (name, .plain), ("  " + text(account["vendor"]), .faint)],
                       right: [(known, known == "not signed in" ? .warn : known == "sign-in unknown" ? .faint : .quiet)])
        }
        rows += [("claude", "Claude"), ("codex", "Codex")].map { Row(key: "add:" + $0, left: [("+  ", .faint), (Icon.agent + " ", .faint), ("\($1) account", .quiet)], right: []) }
        rows[0].heading = "accounts"
        let scopes = state.scopes.filter { $0.context == id }
        rows += scopes.map { Row(key: "move:" + $0.path, left: [(Icon.folder + " ", .faint), ($0.name, .plain)], right: [($0.branch, .faint)]) }
        if !scopes.isEmpty { rows[rows.count - scopes.count].heading = "scopes" }
        return rows
    }

    /// Where a new scope could go: here, in a new folder, or further down.
    private var folderRows: [Row] {
        let known = Dictionary((state?.scopes ?? []).map { ($0.path, $0.context) }, uniquingKeysWith: { first, _ in first })
        var rows = [Row(key: Self.scopeHere, left: [(Icon.plus + " ", .good), ("new scope here", .plain)], right: []),
                    Row(key: Self.newFolder, left: [(Icon.newFolder + " ", .faint), ("new folder", .quiet)], right: [])]
        rows += listing.map { name in
            let path = Self.join(browse ?? "/", name)
            return Row(key: path, left: [(Icon.folder + " ", .faint), (name, .plain)], right: known[path].map { [("scope · \($0)", .faint)] } ?? [])
        }
        if rows.count > 2 { rows[2].heading = "folders" }
        return rows
    }

    private static func join(_ folder: String, _ name: String) -> String { folder == "/" ? "/" + name : folder + "/" + name }

    /// Folders a scope could go in: not hidden, in Finder's order.
    package static func subfolders(_ path: String) -> [String] {
        let manager = FileManager.default
        return ((try? manager.contentsOfDirectory(atPath: path)) ?? []).filter { name in
            var folder: ObjCBool = false
            return !name.hasPrefix(".") && manager.fileExists(atPath: join(path, name), isDirectory: &folder) && folder.boolValue
        }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private func itemRows(_ scope: Picker.Scope) -> [Row] {
        guard let state else { return [] }
        let live = only == nil ? Picker.live(state.sessions, in: scope.path) : []
        var rows = live.enumerated().map { index, session in
            let status: Span = session["waiting"] as? Bool == true ? ("waiting for you", .warn)
                : session["attached"] as? Bool == true ? ("on screen", .good) : (Self.age(session["started_at"]), .faint)
            return Row(key: "tab:" + text(session["id"]), left: [("\(index + 1)  ", .faint), (Self.icon(text(session["agent"])) + " ", .faint), (Picker.name(session), .plain)], right: [status])
        }
        let known = state.identities.reduce(into: [String: String]()) { out, entry in
            if entry.key.hasPrefix(scope.context + "/") { out[String(entry.key.dropFirst(scope.context.count + 1))] = entry.value }
        }
        let choices = Picker.tabs(accounts: state.accounts[scope.context] ?? [], identities: known,
                                  limits: state.limits.filter { $0["context"] as? String == scope.context },
                                  hosts: state.hosts, sessions: state.sessions, scope: scope.path)
        let width = choices.map(\.name.count).max() ?? 0
        rows += choices.map { choice in
            Row(key: choice.key, left: [("+  ", .faint), (Self.icon(choice.key) + " ", .faint), (choice.name.padding(toLength: width + 2, withPad: " ", startingAt: 0), .plain), (choice.detail, .faint)],
                right: [(choice.usage, choice.usage.contains("reached") ? .bad : .quiet)])
        }
        if !live.isEmpty { rows[0].heading = "open" }
        if only == nil, rows.count > live.count { rows[live.count].heading = "new" }
        return rows
    }

    /// A tab's icon, from its agent or from a new tab's key.
    private static func icon(_ kind: String) -> String {
        kind == Picker.shell ? Icon.shell : kind.hasPrefix("ssh") ? Icon.ssh : Icon.agent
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
            case "\t": out.append(.tab)
            case "\u{7f}", "\u{8}": out.append(.backspace)
            case "\u{3}": out.append(.interrupt)
            case _ where first.properties.generalCategory == .control: break
            default: out.append(.text(Character(first)))
            }
        }
        return out
    }

    package mutating func press(_ key: Key) -> Action? {
        (notice, said) = (nil, nil)
        if key == .interrupt { return .quit }
        if let prompt { return answer(prompt, key) }
        switch key {
        case .up, .text("k"): move(-1)
        case .down, .text("j"): move(1)
        case .left, .text("h"):
            guard let browse, focus == .scopes else { back(); break }
            if browse != "/" { visit(URL(filePath: browse).deletingLastPathComponent().path); chosen[.scopes] = browse }
        case .escape:
            if !filter.isEmpty { filter = "" } else if browse != nil { (browse, chosen[.scopes]) = (nil, Self.newScope) } else if only != nil { return .quit } else { back() }
        case .tab: toggle()
        case .right where browse != nil, .text("l") where browse != nil:
            if let row = selected(.scopes), row.key.hasPrefix("/") { visit(row.key) }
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

    /// Scopes, or Contexts, in the middle column.
    private mutating func toggle() {
        guard only == nil, here, browse == nil else { return }
        (chosen[.scopes], other[.scopes]) = (other[.scopes], chosen[.scopes])
        (chosen[.items], other[.items]) = (other[.items], chosen[.items])
        (contexts, focus, filter) = (!contexts, .scopes, "")
    }

    /// Shows a folder while the owner picks where a new scope goes.
    private mutating func visit(_ path: String) {
        (browse, listing, filter, focus) = (path, folders(path), "", .scopes)
        chosen[.scopes] = nil
    }

    /// Hal did what the last action asked for.
    package mutating func done(_ action: Action) {
        switch action {
        case .makeFolder(let path): visit(path)
        case .createScope(let path, let context):
            (browse, contexts, focus) = (nil, false, .scopes)
            chosen[.scopes] = ScopeRegistry.canonical(URL(filePath: path))
            said = "Created \(URL(filePath: path).lastPathComponent) in \(context). An agent there can connect its Git remote."
        case .createContext(let id): (chosen[.scopes], said) = ("context:" + id, "Created Context \(id). Add an account to it.")
        case .move(let path, let context): said = "Moved \(URL(filePath: path).lastPathComponent) to \(context)"
        default: break
        }
    }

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
        case .scopes:
            switch row.key {
            case Self.scopeHere: (prompt, typed) = (.scope, "")
            case Self.newFolder: (prompt, typed) = (.folder, "")
            case Self.newScope: visit("/")
            case Self.newContext: (prompt, typed) = (.context, "")
            case _ where browse != nil: visit(row.key)
            default: enter(.items)
            }
        case .items:
            if let context {
                let rest = String(row.key.drop { $0 != ":" }.dropFirst())
                if row.key.hasPrefix("signin:") { return .login(context: context, account: rest) }
                if row.key.hasPrefix("add:") { (prompt, typed) = (.account(vendor: rest), "\(rest)-\(context)") }
                if row.key.hasPrefix("move:") {
                    (prompt, pick) = (.place(path: rest, name: URL(filePath: rest).lastPathComponent, new: false), contextIDs.firstIndex(of: context) ?? 0)
                }
                return nil
            }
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
        if case .place(let path, _, let new) = prompt {
            let ids = contextIDs
            switch key {
            case .left, .up, .text("h"), .text("k"): pick = max(0, pick - 1)
            case .right, .down, .tab, .text("l"), .text("j"): pick = min(ids.count - 1, pick + 1)
            case .escape: self.prompt = nil
            case .enter:
                self.prompt = nil
                guard ids.indices.contains(pick) else { return nil }
                if new { return .createScope(path: path, context: ids[pick]) }
                return ids[pick] == context ? nil : .move(scope: path, context: ids[pick])
            default: break
            }
            return nil
        }
        switch key {
        case .escape: (self.prompt, typed, filter) = (nil, "", "")
        case .text(let character): typed.append(character)
        case .backspace: _ = typed.popLast()
        case .up where prompt == .find: move(-1)
        case .down where prompt == .find: move(1)
        case .enter:
            self.prompt = nil
            return made(prompt)
        default: break
        }
        if prompt == .find, self.prompt == .find { filter = typed }
        return nil
    }

    /// What a typed name makes. A name that cannot be used keeps the prompt open, under a notice.
    private mutating func made(_ prompt: Prompt) -> Action? {
        func slug(_ limit: Int) -> String { "up to \(limit) lowercase letters, digits and single hyphens" }
        func refuse(_ why: String) -> Action? { (notice, self.prompt) = (why, prompt); return nil }
        switch prompt {
        case .find: return act()
        case .host:
            guard Picker.host(typed) else { notice = "\(typed.isEmpty ? "that" : typed) is not an SSH host"; return nil }
            return open(Picker.ssh + typed)
        case .folder:
            guard let browse else { return nil }
            guard !typed.isEmpty, !typed.hasPrefix("."), !typed.contains("/"), typed.utf8.count <= 255,
                  !typed.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) else {
                return refuse("A folder name can't be empty, start with a dot or hold a slash")
            }
            return .makeFolder(path: Self.join(browse, typed))
        case .scope:
            guard let browse else { return nil }
            guard ScopeName.valid(typed, limit: 64) else { return refuse("A scope name is " + slug(64)) }
            guard !listing.contains(typed) else { return refuse("\(typed) is already here") }
            guard !contextIDs.isEmpty else { notice = "There is no Context yet. Tab shows Contexts, where you can make one"; return nil }
            (self.prompt, pick) = (.place(path: Self.join(browse, typed), name: typed, new: true), 0)
            return nil
        case .context:
            guard ScopeName.valid(typed, limit: 32) else { return refuse("A Context ID is " + slug(32)) }
            return .createContext(id: typed)
        case .account(let vendor):
            guard let context else { return nil }
            guard ScopeName.valid(typed, limit: 32) else { return refuse("An account ID is " + slug(32)) }
            return .addAccount(context: context, vendor: vendor, id: typed)
        case .close, .place: return nil
        }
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
            let second = min(max(longest(state?.scopes.map(\.name) ?? []) + 11, 26), 40)
            // Too narrow for all of them: only the column in use. Folders to choose from, and another machine, take the width of two.
            let merged = browse != nil || !here, alone = merged && connecting != nil ? Column.scopes : focus
            let widths = merged && width >= first + 40 ? [first, width - first, 0]
                : !merged && width >= first + second + 30 ? [first, second, width - first - second] : (0..<3).map { $0 == alone.rawValue ? width : 0 }
            panels = [Column.machines, .scopes, .items].filter { widths[$0.rawValue] > 0 }.map { panel($0, widths[$0.rawValue], body) }
        }
        return (0..<body).map { row in panels.map { $0[row] }.joined() } + [footer(width)]
    }

    private func panel(_ column: Column, _ width: Int, _ height: Int) -> [String] {
        let focused = column == focus, edge = "\u{1b}[\((focused ? Style.accent : .faint).rawValue)m"
        let kind = contexts ? "contexts" : "scopes"
        let title: String = switch column {
        case .machines: "machines"
        case .scopes: !here ? chosen[.machines] ?? "" : browse.map { "new scope in " + $0 } ?? (others.isEmpty ? "\(name) · \(kind)" : kind)
        case .items: contexts ? context ?? "" : scope?.name ?? ""
        }
        // A long folder path keeps its end, where the owner is.
        let room = max(0, width - 6), clean = clip(title, .max)
        let shown = title.isEmpty ? "" : " " + (browse != nil && clean.count > room ? "…" + clean.suffix(max(0, room - 1)) : clip(title, room)) + " "
        let top = "\(edge)╭\u{1b}[\((focused ? Style.good : .quiet).rawValue);1m\(shown)\u{1b}[0m\(edge)" + String(repeating: "─", count: width - 2 - shown.count) + "╮"
        var above: [String] = [], inside = width - 2
        if column == .items, let scope {
            above = [fit([(" \(Icon.context) \(scope.context)   \(Icon.branch) \(scope.branch)", .quiet)], inside), fit([], inside)]
        }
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
            if !here, let connecting, connecting == chosen[.machines] {
                return ("\(Icon.key) Connecting to \(connecting)… If SSH asks, confirm with your key or Touch ID.", .plain)
            }
            if !here { return ("Enter opens \(chosen[.machines] ?? "")", .faint) }
            guard let state else { return ("Reading…", .faint) }
            if let problem = state.problem { return (problem, .bad) }
            if browse == nil, rows(column).isEmpty { return ("Nothing matches", .faint) }
            if contexts, state.contexts.isEmpty { return ("No Context yet.", .faint) }
            return !contexts && browse == nil && state.scopes.isEmpty ? ("No scope yet.", .faint) : nil
        case .items:
            if scope != nil || context != nil { return rows(column).isEmpty ? ("Nothing matches", .faint) : nil }
            switch selected(.scopes)?.key {
            case Self.newScope?:
                return ("Pick any folder on \(name). Halcyon gives the new scope SPEC.md, AGENTS.md, CONTRIBUTING.md and deltas/, "
                        + "makes it a Git repository with a first commit, and puts it in the Context you choose.", .faint)
            case Self.newContext?:
                return ("A Context groups scopes with the accounts their agents sign in with. Its jobs and evidence stay apart from other Contexts'.", .faint)
            default: return nil
            }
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
        if let said { return fit([(" " + said, .good)], width) }
        if connecting != nil { return fit([(" ctrl-c", .quiet), (" cancels  ", .faint)], width) }
        func ask(_ label: String) -> String { fit([(" \(label) ", .accent), (typed + "▏", .strong)], width) }
        switch prompt {
        case .find: return ask("find")
        case .host: return ask("ssh")
        case .folder: return ask("new folder")
        case .scope: return ask("new scope")
        case .context: return ask("new context")
        case .account(let vendor): return ask("new \(vendor) account")
        case .close(_, let name): return fit([(" Close \(name)? This ends it. ", .warn), ("y", .strong), (" yes   any other key keeps it", .faint)], width)
        case .place(_, let name, let new):
            let ids = contextIDs.enumerated().flatMap { index, id -> [Span] in [(" ", .plain), (" \(id) ", index == pick ? .picked : .quiet)] }
            return fit([(" Context for \(name): ", .accent)] + ids + [("   ←→ choose  ↵ \(new ? "create" : "move")  esc cancel", .faint)], width)
        case nil: if let problem, state?.problem == nil { return fit([(" " + problem, .bad)], width) }
        }
        var hints: [(String, String)]
        if browse != nil {
            hints = [("←→", "folders"), ("↵", "choose"), ("/", "find"), ("esc", "cancel")]
        } else if only != nil {
            hints = [("↵", "open"), ("/", "find"), ("esc", "back")]
        } else {
            let key = focus == .items ? selected(.items)?.key ?? "" : ""
            let enter = key.hasPrefix("signin:") ? "sign in" : key.hasPrefix("move:") ? "move to another Context" : key.hasPrefix("add:") ? "add"
                : focus == .items || !here ? "open" : "choose"
            hints = [("←→", "move"), ("↵", enter), ("/", "find")]
            if !contexts { hints += [("n", "new")] + (tab(focus == .items ? selected(.items) : nil) != nil ? [("x", "close")] : []) }
            if here { hints.append(("⇥", contexts ? "scopes" : "contexts")) }
            hints.append(("q", "quit"))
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
