import AppKit
import BarChild
import BarSession
import DesktopProfile
import FilesLink
import HalcyonAppearance
import HalcyonUI
import LauncherCore
import NativeBar
import Scopes
import SuiteLink
import SuiteModel

private enum LauncherAction {
    case route(String), keepAwake, allowSleep, restart, theme(DesktopTheme), settings, files, capture(String)
}

/// One row: what it shows and what Enter does. Window titles stay in memory.
private struct LauncherRow {
    enum Kind {
        case app(AppEntry), window(LauncherWindow), value(String), clip(UUID)
        case command(String, String), action(String, LauncherAction), scope(String), note
    }
    var title: String
    var detail = ""
    var symbol: String?
    var bundle: String?
    let kind: Kind

    var line: LauncherLine {
        if case .note = kind { return LauncherLine(title: title, note: true) }
        return LauncherLine(title: title, detail: detail, symbol: symbol)
    }

    var key: String? {
        switch kind {
        case .app(let app): "a" + app.bundleID
        case .window(let window): "w\(window.id)"
        case .scope(let path): "s" + path
        default: nil
        }
    }
}

/// The bar asks; only the WM focuses, moves or launches (HAL-OPS).
@MainActor
final class Launcher: NSObject, NSTextFieldDelegate {
    weak var owner: Panels?
    private let revision: String
    private let routes: Set<String>
    private let slots: [Int]
    private var history: LauncherHistory
    private var panel: SurfacePanel?
    private let card: LauncherCard
    private var field: NSTextField { card.field }
    private var snapshot: LauncherSnapshot?
    private var titles: [UInt64: String] = [:]
    private var drill: (bundle: String, app: String, query: String)?
    private var rows: [LauncherRow] = []
    private var selected = 0
    private var apps: [AppEntry] = []
    private var clips: [ClipPreview]?
    private var terminal: [TerminalHistory.Entry]?
    private var scopes: [ScopeSummary]?
    private var notes: [LauncherScope: String] = [:]
    private var fetching: Set<LauncherScope> = []
    private var generation: UInt64 = 0
    private var icons: [String: NSImage] = [:]
    // One lane, so a close and a quick reopen reach Input in order.
    private let input = DispatchQueue(label: "io.halcyon.bar.launcher")

    private nonisolated static let residents: Set = ["io.halcyon.wm", "io.halcyon.bar", "io.halcyon.input"]

    init(_ snapshot: ProfileSnapshot) {
        revision = snapshot.revision
        routes = snapshot.profile.routes
        slots = Array(snapshot.profile.banks.joined())
        let home = FileManager.default.homeDirectoryForCurrentUser
        history = LauncherHistory(file: home.appendingPathComponent(
            "Library/Application Support/Halcyon/Launcher/\(snapshot.profile.id).json"))
        history.load()
        card = LauncherCard(theme: .standard)
        super.init()
        field.delegate = self
        card.list.icon = { [weak self] index in
            guard let self, rows.indices.contains(index) else { return nil }
            return icon(rows[index])
        }
        card.list.click = { [weak self] index in
            self?.selected = index
            self?.enter(shift: NSEvent.modifierFlags.contains(.shift))
        }
    }

    private var closedAt: UInt64 = 0
    /// Open, or closed in the last two seconds while macOS hands focus back (D56).
    var engaged: Bool { panel != nil || BarChild.now - closedAt < 2_000_000_000 }

    // MARK: WM deliveries

    func present(_ next: LauncherSnapshot) {
        if panel != nil, drill == nil, snapshot?.mode == .windows, next.mode == .windows {
            // Cmd+Tab again: the same list, one row down.
            snapshot = next
            refresh(keep: true)
            move(1)
            return
        }
        close()
        snapshot = next
        show()
        refresh()
        if next.mode == .search { loadApps() }
    }

    func receive(_ delivery: LauncherTitles) {
        guard panel != nil, delivery.revision == snapshot?.revision else { return }
        for item in delivery.items { titles[item.id] = item.title }
        refresh(keep: true)
    }

    func close() {
        guard let panel else { return }
        self.panel = nil
        NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: panel)
        panel.orderOut(nil)
        panel.close()
        closedAt = BarChild.now
        clipboard(.launcher(open: false), quiet: true)
        // Typing never activates the bar. If anything did, give the keys back.
        if NSApp.isActive { NSApp.deactivate() }
        generation &+= 1
        (snapshot, drill, clips, terminal, scopes) = (nil, nil, nil, nil, nil)
        titles = [:]
        notes = [:]
        fetching = []
        rows = []
        field.stringValue = ""
    }

    func apply(_ theme: DesktopTheme) {
        if panel != nil { card.apply(theme) }
    }

    // MARK: Panel

    private func show() {
        guard let owner else { return }
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main
        else { return }
        let size = LauncherCard.size
        let area = screen.visibleFrame
        let frame = CGRect(x: (area.midX - size.width / 2).rounded(),
                           y: (area.maxY - area.height * 0.18 - size.height).rounded(),
                           width: size.width, height: size.height)
        let panel = SurfacePanel(frame: frame, role: .prompt)
        panel.contentView = card
        panel.ignoresMouseEvents = false
        self.panel = panel
        // D56: the launcher is the bar's only surface that takes keys. It never activates the bar.
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(field)
        clipboard(.launcher(open: true), quiet: true)
        card.apply(owner.painter.theme)
        NotificationCenter.default.addObserver(self, selector: #selector(resigned),
                                               name: NSWindow.didResignKeyNotification, object: panel)
    }

    @objc private func resigned(_ notification: Notification) { close() }

    private func placeholder() {
        let text = if let drill { "Choose a \(drill.app) window" }
            else if snapshot?.mode == .windows { "Search open windows" }
            else { "Search apps   > clipboard   ! terminal   : actions" }
        card.placeholder(text)
    }

    // MARK: Keys

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.insertTab(_:)): move(1)
        case #selector(NSResponder.moveUp(_:)), #selector(NSResponder.insertBacktab(_:)): move(-1)
        case #selector(NSResponder.insertNewline(_:)):
            enter(shift: (NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags).contains(.shift))
        case #selector(NSResponder.cancelOperation(_:)): escape()
        default: return false
        }
        return true
    }

    func controlTextDidChange(_ notification: Notification) { refresh() }

    private func move(_ step: Int) {
        guard !rows.isEmpty else { return }
        selected = (selected + step + rows.count) % rows.count
        show(selection: true)
    }

    private func escape() {
        guard let drill else { close(); return }
        self.drill = nil
        field.stringValue = drill.query
        refresh()
    }

    private func enter(shift: Bool) {
        guard rows.indices.contains(selected), let snapshot else { return }
        let request = snapshot.revision
        switch rows[selected].kind {
        case .note: return
        case .app(let app):
            let open = snapshot.windows.filter { $0.bundle == app.bundleID }.sorted { $0.rank < $1.rank }
            remember("app:" + app.bundleID)
            switch Arrival(windows: open.count, anyway: shift) {
            case .launch: finish(.launch(revision: request, bundle: app.bundleID))
            case .go: finish(.window(revision: request, id: open[0].id))
            case .choose:
                drill = (app.bundleID, app.name, field.stringValue)
                field.stringValue = ""
                let missing = open.map(\.id).filter { titles[$0] == nil }
                if !missing.isEmpty { owner?.feed.launcher(.titles(revision: request, ids: missing)) }
                refresh()
            }
        case .window(let window):
            if shift, let drill { finish(.launch(revision: request, bundle: drill.bundle)) }
            else { finish(.window(revision: request, id: window.id)) }
        case .value(let value):
            copy(value)
            close()
        case .clip(let id):
            close()
            clipboard(.restore(id))
        case .command(let command, let directory):
            copy(command)
            if shift { finish(.terminal(revision: request, directory: directory)) } else { close() }
        case .scope(let path):
            finish(.terminal(revision: request, directory: path))
        case .action(let id, let action):
            remember("action:" + id)
            close()
            perform(action, revision: request)
        }
    }

    private func finish(_ request: LauncherRequest) {
        close()
        owner?.feed.launcher(request)
    }

    private func remember(_ key: String) { try? history.record(key, now: Date()) }

    /// Input owns the pasteboard (D52); the bar only asks.
    private func copy(_ text: String) { clipboard(.copy(text)) }

    // MARK: Rows

    private func refresh(keep: Bool = false) {
        guard let snapshot, panel != nil else { return }
        let previous = keep && rows.indices.contains(selected) ? rows[selected].key : nil
        let query = LauncherQuery.parse(field.stringValue, windowsOnly: snapshot.mode == .windows || drill != nil)
        switch query.scope {
        case .windows: rows = windowRows(query.text, snapshot)
        case .apps: rows = appRows(query.text, snapshot)
        case .clipboard: rows = clipRows(query.text)
        case .terminal: rows = terminalRows(query.text)
        case .actions: rows = actionRows(query.text)
        case .scopes: rows = scopeRows(query.text)
        }
        if let previous, let index = rows.firstIndex(where: { $0.key == previous }) {
            selected = index
        } else {
            // Cmd+Tab starts on the previous window, as the system switcher does.
            selected = snapshot.mode == .windows && drill == nil && query.text.isEmpty && rows.count > 1 ? 1 : 0
        }
        placeholder()
        switch query.scope {
        case .windows: card.title(drill?.app ?? "Windows", icon: "macwindow.on.rectangle")
        case .apps: card.title("Launcher", icon: "magnifyingglass")
        case .clipboard: card.title("Clipboard", icon: "doc.on.clipboard")
        case .terminal: card.title("Terminal history", icon: "terminal")
        case .actions: card.title("Actions", icon: "command")
        case .scopes: card.title("Scopes", icon: "folder")
        }
        show(selection: false)
    }

    private func show(selection changed: Bool) {
        card.list.lines = rows.map(\.line)
        card.list.selected = selected
        if rows.indices.contains(selected) {
            card.list.setAccessibilityValue(rows[selected].title + (rows[selected].detail.isEmpty ? "" : ", " + rows[selected].detail))
            if changed { NSAccessibility.post(element: card.list, notification: .valueChanged) }
        }
    }

    private func windowRows(_ text: String, _ snapshot: LauncherSnapshot) -> [LauncherRow] {
        var windows = snapshot.windows.sorted { $0.rank < $1.rank }
        if let drill { windows = windows.filter { $0.bundle == drill.bundle } }
        return Matcher.rank(windows, query: text, key: { "\($0.app) \(self.titles[$0.id] ?? "")" }, boost: { _ in 0 })
            .map { window in
                let title = titles[window.id].flatMap { $0.isEmpty ? nil : $0 } ?? window.app
                let detail = drill == nil ? "\(window.app) · \(window.slot)" : "Workspace \(window.slot)"
                return LauncherRow(title: title, detail: detail, bundle: window.bundle, kind: .window(window))
            }
    }

    private func appRows(_ text: String, _ snapshot: LauncherSnapshot) -> [LauncherRow] {
        var result: [LauncherRow] = []
        // A bare number is not a calculation; an expression is.
        if text.contains(where: \.isNumber), Double(text) == nil, let value = Calculator.evaluate(text) {
            let shown = Calculator.format(value)
            result.append(LauncherRow(title: "= " + shown, detail: "Copy", symbol: "equal.circle", kind: .value(shown)))
        }
        let open = Dictionary(grouping: snapshot.windows, by: \.bundle)
        let now = Date()
        let ranked = Matcher.rank(apps, query: text, key: \.name, boost: { self.history.boost("app:" + $0.bundleID, now: now) })
        result += ranked.prefix(60).map { app in
            LauncherRow(title: app.name, detail: workspaceLabel(open[app.bundleID]?.map(\.slot) ?? []),
                        bundle: app.bundleID, kind: .app(app))
        }
        if result.isEmpty { result.append(note(apps.isEmpty ? "Looking for apps…" : "No matching apps")) }
        return result
    }

    private func clipRows(_ text: String) -> [LauncherRow] {
        guard let clips else { fetch(.clipboard); return [note("Reading clipboard history…")] }
        let rows = Matcher.rank(clips, query: text, key: \.label, boost: { _ in 0 })
            .map { LauncherRow(title: $0.label, symbol: "doc.on.clipboard", kind: .clip($0.id)) }
        return rows.isEmpty ? [note(notes[.clipboard] ?? "No matching clipboard items")] : rows
    }

    private func terminalRows(_ text: String) -> [LauncherRow] {
        guard let terminal else { fetch(.terminal); return [note("Reading terminal history…")] }
        let home = NSHomeDirectory()
        let rows = Matcher.rank(terminal, query: text, key: \.command, boost: { _ in 0 }).prefix(200).map { entry in
            let place = entry.directory.hasPrefix(home) ? "~" + entry.directory.dropFirst(home.count) : entry.directory
            return LauncherRow(title: entry.command.replacingOccurrences(of: "\n", with: " ⏎ "), detail: place,
                               symbol: "terminal", kind: .command(entry.command, entry.directory))
        }
        return rows.isEmpty ? [note(notes[.terminal] ?? "No matching commands")] : Array(rows)
    }

    /// Enter opens a terminal in the scope. Context and folder show beside the name.
    private func scopeRows(_ text: String) -> [LauncherRow] {
        guard let scopes else { fetch(.scopes); return [note("Finding scopes…")] }
        let home = NSHomeDirectory()
        let rows = Matcher.rank(scopes.filter(\.exists), query: text, key: \.name, boost: { _ in 0 }).map { scope in
            let place = scope.path.path.hasPrefix(home + "/") ? "~" + scope.path.path.dropFirst(home.count) : scope.path.path
            return LauncherRow(title: scope.name, detail: (scope.context ?? "no Context") + " · " + place,
                               symbol: "folder", kind: .scope(scope.path.path))
        }
        return rows.isEmpty ? [note(notes[.scopes] ?? "No matching scopes")] : rows
    }

    private func actionRows(_ text: String) -> [LauncherRow] {
        let now = Date()
        let rows = Matcher.rank(actions(), query: text, key: \.title, boost: { row in
            guard case .action(let id, _) = row.kind else { return 0 }
            return self.history.boost("action:" + id, now: now)
        })
        return rows.isEmpty ? [note("No matching actions")] : rows
    }

    private func actions() -> [LauncherRow] {
        func row(_ id: String, _ title: String, _ symbol: String, _ action: LauncherAction) -> LauncherRow {
            LauncherRow(title: title, symbol: symbol, kind: .action(id, action))
        }
        var rows = [("window.solo", "Toggle solo", "rectangle.inset.filled"),
                    ("window.fullscreen", "Toggle fullscreen", "arrow.up.left.and.arrow.down.right"),
                    ("window.float", snapshot?.floating == true ? "Stop floating" : snapshot?.floating == false ? "Float window" : "Toggle floating",
                     "macwindow.on.rectangle"),
                    ("window.close", "Close window", "xmark.rectangle")]
            .filter { routes.contains($0.0) }
            .map { row($0.0, $0.1, $0.2, .route($0.0)) }
        rows += slots.filter { routes.contains("workspace.\($0)") }
            .map { row("workspace.\($0)", "Workspace \($0)", "square.grid.2x2", .route("workspace.\($0)")) }
        rows.append(row("power.awake", "Keep awake for an hour", "cup.and.saucer", .keepAwake))
        if owner?.feed.awake.hold != nil { rows.append(row("power.sleep", "Allow sleep", "moon", .allowSleep)) }
        rows.append(row("power.restart", "Restart…", "restart", .restart))
        rows += DesktopTheme.allCases.filter { $0 != owner?.painter.theme }
            .map { row("theme." + $0.rawValue, "Theme: " + $0.name, "paintpalette", .theme($0)) }
        rows.append(row("settings", "Open Settings", "gearshape", .settings))
        if routes.contains("app.yazi") { rows.append(row("files.home", "Files home", "folder", .files)) }
        if routes.contains("app.halcyon") { rows.append(row("app.halcyon", "Agents and machines", "terminal", .route("app.halcyon"))) }
        rows += [("still", "Capture selection"), ("full", "Capture display"),
                 ("gif", "Record GIF"), ("video", "Toggle recording")]
            .map { row("capture." + $0.0, $0.1, "camera.viewfinder", .capture($0.0)) }
        return rows
    }

    private func note(_ text: String) -> LauncherRow { LauncherRow(title: text, kind: .note) }

    // MARK: Sources

    private func loadApps() {
        let current = generation
        let home = FileManager.default.homeDirectoryForCurrentUser
        DispatchQueue.global(qos: .userInitiated).async {
            let found = AppCatalog.scan(AppCatalog.directories(home: home)).filter { !Self.residents.contains($0.bundleID) }
            DispatchQueue.main.async { [weak self] in
                guard let self, generation == current else { return }
                apps = found
                refresh(keep: true)
            }
        }
    }

    /// Fetched once per search, off the main thread. Nothing is cached after close.
    private func fetch(_ scope: LauncherScope) {
        guard fetching.insert(scope).inserted else { return }
        let current = generation, revision = self.revision
        let home = FileManager.default.homeDirectoryForCurrentUser
        DispatchQueue.global(qos: .userInitiated).async {
            var clips: [ClipPreview]?, commands: [TerminalHistory.Entry]?, found: [ScopeSummary]?, note: String?
            if scope == .scopes {
                if let machine = try? ScopeMachine.load(home: home, hostname: ScopeMachine.localHostname) {
                    found = ScopeDiscovery.scan(machine, contexts: (try? ScopeRegistry.contexts(machine)) ?? [:])
                    if found?.isEmpty == true { note = "No scopes yet. Create one with halcyon scope new" }
                } else {
                    found = []
                    note = "Scope settings are invalid. Run halcyon scope list for details"
                }
            } else if scope == .clipboard {
                let reading = try? ServiceClient.clipboard(.history, revision: revision)
                clips = reading?.recent ?? []
                note = reading == nil ? "Clipboard history is unavailable"
                    : reading?.mode != .active && clips?.isEmpty == true ? "Clipboard history is off. Turn it on in Settings."
                    : nil
            } else if let atuin = TerminalHistory.executable(home: home) {
                let output = try? BarChild.capture(atuin.path, TerminalHistory.arguments,
                                                   timeout: 2_000_000_000, limit: 2_097_152)
                commands = output.map(TerminalHistory.parse) ?? []
                if output == nil { note = "Terminal history is unavailable" }
            } else {
                commands = []
                note = "Terminal history needs atuin"
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, generation == current else { return }
                if scope == .clipboard { self.clips = clips } else if scope == .scopes { scopes = found } else { terminal = commands }
                notes[scope] = note
                refresh()
            }
        }
    }

    private func clipboard(_ action: ClipboardAction, quiet: Bool = false) {
        let revision = self.revision
        input.async {
            let done = (try? ServiceClient.clipboard(action, revision: revision)) != nil
            if !done && !quiet { DispatchQueue.main.async { NSSound.beep() } }
        }
    }

    private func perform(_ action: LauncherAction, revision: UInt64) {
        guard let owner else { return }
        switch action {
        case .route(let route): owner.feed.launcher(.action(revision: revision, route: route))
        case .files: owner.feed.launcher(.launch(revision: revision, bundle: "io.halcyon.files"))
        case .keepAwake:
            if !owner.feed.machine.accept(.keepAwake(.system, .hour)) { NSSound.beep() }
        case .allowSleep:
            if let id = owner.feed.awake.hold?.id, !owner.feed.machine.accept(.endHold(id)) { NSSound.beep() }
        case .restart:
            DispatchQueue.global(qos: .userInitiated).async { _ = RestartPrompt.confirm() }
        case .theme(let theme):
            if owner.themes.choose(theme) { FilesLink.refreshTheme() } else { NSSound.beep() }
        case .settings: owner.openSettings()
        case .capture(let mode): owner.capture(mode)
        }
    }

    private func icon(_ row: LauncherRow) -> NSImage? {
        guard let bundle = row.bundle else { return nil }
        if let cached = icons[bundle] { return cached }
        let url: URL? = if case .app(let app) = row.kind { app.url }
            else { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) }
        guard let url else { return nil }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        icons[bundle] = image
        return image
    }
}
