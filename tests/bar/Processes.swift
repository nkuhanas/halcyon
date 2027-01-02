import AppKit
import HalcyonUI
import BarChild
import BarMemory
import NativeBar
import SuiteModel
import HalcyonAppearance
import Darwin
import Foundation

extension Checks {
    private static func entry(_ pid: pid_t, _ label: String, _ mib: Int, canEnd: Bool = true) -> MemoryRow {
        .init(id: .init(pid: pid, birth: 100, owner: getuid(), name: label),
              footprint: UInt64(mib) * 1_048_576, controllable: canEnd)
    }

    static func processes() throws {
        let rank = Footprints([entry(9, "A", 12), entry(8, "B", 12), entry(10, "C", 1280)])
        try expect(rank.rows.map(\.id.pid) == [10, 8, 9], "footprint order and deterministic tie")
        try expect(rank.rows[0].size == "1.25 GiB" && rank.rows[1].size == "12.0 MiB", "memory units")
        for item in [entry(1, "test", 1), entry(getpid(), "test", 1), entry(getppid(), "test", 1),
                     entry(200, "halcyon-wm", 1), entry(200, "halcyon-bar", 1), entry(200, "launchd", 1)] {
            try expect(!Footprints.permitted(item.id, real: getuid(), saved: getuid(), flags: 0), "protected target")
        }
        let mine = entry(400, "worker", 5)
        try expect(!Footprints.permitted(mine.id, real: 0, saved: 0, flags: 0), "other owner")
        try expect(!Footprints.permitted(mine.id, real: getuid(), saved: getuid(),
                                         flags: UInt32(PROC_FLAG_SYSTEM)), "system service")
        for display in [laptop, external] {
            for anchor in [0, 110, display.bounds.width] {
                let f = MemoryCard.frame(rail: display.rail, screen: display.bounds, anchor: anchor)
                try expect(display.bounds.contains(f) && f.maxY < display.rail.minY, "panel placement")
            }
        }

        for mode in [EndRequest.Choice.quit, .force] {
            // Only a direct test child can enter this loop. Never look up an
            // unrelated process by name or take a PID from the command line.
            let pid = try BarChild.launch("/bin/sleep", ["8"])
            var status: Int32 = 0
            var reaped = false
            defer {
                if !reaped && waitpid(pid, &status, WNOHANG) == 0 {
                    kill(pid, SIGKILL)
                    while waitpid(pid, &status, 0) < 0 && errno == EINTR {}
                }
            }
            usleep(25_000)
            guard let row = Footprints.row(pid), row.controllable, row.id.name == "sleep" else {
                throw Failure("cannot inspect disposable child")
            }
            let impostor = MemoryRow(id: .init(pid: pid, birth: row.id.birth + 1, owner: getuid(), name: row.id.name),
                                     footprint: 1, controllable: true)
            try expect(EndRequest(impostor) == nil, "recycled PID")
            guard let stale = EndRequest(row, now: 1), let old = EndRequest(row),
                  let request = EndRequest(row) else { throw Failure("test child identity binding") }
            try expect(stale.submit(.force, now: 30_000_000_001) == .expired && waitpid(pid, &status, WNOHANG) == 0,
                       "expired process action")
            try expect(request.submit(mode) == .submitted, "scoped signal")
            try expect(request.submit(mode) == .alreadySent, "duplicate dispatch")
            for _ in 0..<200 {
                if waitpid(pid, &status, WNOHANG) == pid { reaped = true; break }
                usleep(5_000)
            }
            try expect(reaped && status & 127 == (mode == .force ? SIGKILL : SIGTERM), "wrong signal or timeout")
            try expect(old.submit(.force) == .changed && EndRequest(row) == nil, "stale confirmation")
        }
        print("PASS · memory sort, units, protected processes, PID lifetime, expiry and reaped TERM/KILL test children")
    }

    // Opt-in aggregate qualification. No identifiers, row text, paths,
    // application metadata, termination rights or live controls.
    static func scanCost() throws {
        var duration: [UInt64] = [], readable = [Int](), missing = [Int](), eligible = [Int]()
        func micros() -> UInt64 {
            var usage = rusage()
            getrusage(RUSAGE_SELF, &usage)
            let u = usage.ru_utime, s = usage.ru_stime
            return UInt64(u.tv_sec + s.tv_sec) * 1_000_000 + UInt64(u.tv_usec + s.tv_usec)
        }
        let start = micros()
        for _ in 0..<100 {
            let t = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
            guard let snapshot = Footprints.sample() else { throw Failure("cannot read process table") }
            duration.append((clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - t) / 1000)
            readable.append(snapshot.rows.count)
            eligible.append(snapshot.rows.filter(\.controllable).count)
            missing.append(snapshot.unavailable)
            try expect(!snapshot.truncated && snapshot.rows.contains(where: { $0.id.pid == getpid() && !$0.controllable }),
                       "partial table or own process not protected")
            try expect(zip(snapshot.rows, snapshot.rows.dropFirst()).allSatisfy { $0.footprint >= $1.footprint },
                       "process ranking")
        }
        let elapsed = micros() - start
        duration.sort()
        let result: [String: UInt64] = [
            "scans": UInt64(duration.count), "p50US": duration[49], "p95US": duration[94],
            "p99US": duration[98], "maxUS": duration[99], "totalCPUUS": elapsed,
            "minRows": UInt64(readable.min()!), "maxRows": UInt64(readable.max()!),
            "minEligible": UInt64(eligible.min()!), "maxEligible": UInt64(eligible.max()!),
            "minUnavailable": UInt64(missing.min()!), "maxUnavailable": UInt64(missing.max()!)
        ]
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        print(String(decoding: try encoder.encode(result), as: UTF8.self))
    }

    /// Fixture rows only: no app, title, clipboard item or command from this Mac.
    static func launcherImage(_ directory: URL, theme: DesktopTheme) throws {
        func pixels(_ view: NSView) throws -> NSBitmapImageRep {
            guard let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw Failure("launcher") }
            view.cacheDisplay(in: view.bounds, to: image)
            return image
        }
        let card = LauncherCard(theme: theme)
        card.placeholder("Search apps   > clipboard   ! terminal   : actions")
        card.title("Launcher", icon: "magnifyingglass")
        let lines = [LauncherLine(title: "= 42", detail: "Copy", symbol: "equal.circle"),
                     LauncherLine(title: "Notes", detail: "3 · 7", symbol: "note.text"),
                     LauncherLine(title: "Terminal", detail: "5", symbol: "terminal"),
                     LauncherLine(title: "Toggle floating", symbol: "macwindow.on.rectangle"),
                     LauncherLine(title: "No matching apps", note: true)]
        card.list.lines = lines
        card.list.selected = 1
        let shown = try pixels(card)
        guard let png = shown.representation(using: .png, properties: [:]) else { throw Failure("launcher PNG") }
        try png.write(to: directory.appendingPathComponent("launcher.png"))
        // A live theme change repaints in place and keeps the rows and selection.
        let other = DesktopTheme.allCases.first { $0 != theme }!
        card.apply(other)
        let changed = try pixels(card)
        try expect(shown.colorAt(x: 340, y: 30) != changed.colorAt(x: 340, y: 30), "launcher theme change")
        try expect(card.list.lines == lines && card.list.selected == 1, "launcher state retention")
        card.apply(theme)
        try expect(try pixels(card).tiffRepresentation == shown.tiffRepresentation, "launcher theme return")
        try launcherEditing()
    }

    /// The bar has no Edit menu: the card itself turns Cmd+A, X and Z into edits. Nothing else is taken.
    static func launcherEditing() throws {
        let card = LauncherCard(theme: .standard)
        let window = NSWindow(contentRect: card.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = card
        card.field.stringValue = "12*7"
        try expect(window.makeFirstResponder(card.field), "launcher field focus")
        guard let editor = window.firstResponder as? NSTextView else { throw Failure("launcher field editor") }
        func chord(_ key: String, _ flags: NSEvent.ModifierFlags = .command) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber,
                             context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: 0)!
        }
        editor.setSelectedRange(NSRange(location: 4, length: 0))
        try expect(card.performKeyEquivalent(with: chord("a")) && editor.selectedRange() == NSRange(location: 0, length: 4),
                   "launcher select all")
        try expect(!card.performKeyEquivalent(with: chord("q")) && !card.performKeyEquivalent(with: chord("a", [.command, .option])),
                   "launcher leaves other chords")
        editor.allowsUndo = true
        editor.insertText("9", replacementRange: editor.selectedRange())
        try expect(editor.string == "9" && card.performKeyEquivalent(with: chord("z")) && editor.string == "12*7", "launcher undo")
    }

    static func memoryImage(_ directory: URL, theme: DesktopTheme = .standard) throws {
        if theme == .standard {
            for option in DesktopTheme.allCases where option != .standard {
                try memoryImage(directory.appendingPathComponent(option.rawValue), theme: option)
            }
        }
        let app = NSApplication.shared
        guard app.activationPolicy() != .regular || app.setActivationPolicy(.accessory) else {
            throw Failure("offscreen policy")
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let list = Footprints([
            entry(513, "Browser", 2412), entry(1045, "Editor", 1638),
            entry(235, "WindowServer", 952, canEnd: false), entry(1793, "Terminal", 660),
            entry(712, "Video player", 527), entry(2511, "Worker", 315),
            entry(1502, "Chat", 211), entry(899, "Mail", 186), entry(923, "Calendar", 95),
            entry(219, "System service", 89, canEnd: false), entry(133, "Audio", 20)
        ])
        var selection: DesktopTheme?
        let menu = BarDetails(theme: theme, summary: "2 displays  ·  10/10 readings",
                              workspace: "Workspace counts current", policy: "Display kept awake",
                              login: true, choose: { selection = $0 }, stop: {}, close: {})
        menu.layoutSubtreeIfNeeded()
        guard let image = menu.bitmapImageRepForCachingDisplay(in: menu.bounds) else { throw Failure("settings") }
        menu.cacheDisplay(in: menu.bounds, to: image)
        guard let png = image.representation(using: .png, properties: [:]) else { throw Failure("settings PNG") }
        try png.write(to: directory.appendingPathComponent("themes.png"))
        var sent: [MachineAction] = []
        let power = PowerCard(theme: theme, display: 55, request: { sent.append($0) }, close: {})
        var sample = PowerReading()
        sample.disabled = false
        sample.sampled = 1
        sample.state = .normal
        sample.supply = .adapter
        sample.lidClosed = false
        sample.percent = 76
        sample.charging = true
        power.refresh(sample, at: 10)
        power.layoutSubtreeIfNeeded()
        guard let surface = power.bitmapImageRepForCachingDisplay(in: power.bounds) else { throw Failure("power") }
        power.cacheDisplay(in: power.bounds, to: surface)
        guard let bytes = surface.representation(using: .png, properties: [:]) else { throw Failure("power PNG") }
        try bytes.write(to: directory.appendingPathComponent("power.png"))
        try launcherImage(directory, theme: theme)
        let powerButtons = power.subviews.compactMap { $0 as? PanelButton }
        powerButtons.first { $0.title == "Mac" }?.performClick(nil)
        powerButtons.first { $0.title == "Mac + display" }?.performClick(nil)
        let hold = Hold(kind: .system, duration: .hour, now: 1)
        sample.hold = hold
        sample.state = .held
        sample.systemHeld = true
        power.refresh(sample, at: 2)
        powerButtons.first { $0.title == "End timer" }?.performClick(nil)
        try expect(sent == [.keepAwake(.system, .hour), .keepAwake(.display, .hour), .endHold(hold.id)],
                   "power powerButtons")
        var asked: [ClipCard.Action] = []
        let clip = ClipCard(theme: theme, display: 2, request: { asked.append($0) }, close: {})
        let clipButtons = clip.subviews.compactMap { $0 as? PanelButton }
        clip.refresh(nil, length: 30, mic: false, level: 100)
        clipButtons.first { $0.title == "Save clip" }?.performClick(nil)
        clipButtons.first { $0.title == "Turn on" }?.performClick(nil)
        clip.refresh(Checks.clip, length: 30, mic: false, level: 100)
        for title in ["Save clip", "Turn off", "Add mic", "Length…"] { clipButtons.first { $0.title == title }?.performClick(nil) }
        try expect(asked == [.toggle, .save, .toggle, .mic, .settings], "nothing to save while clipping is off")
        guard let level = clip.subviews.compactMap({ $0 as? PanelSlider }).first else { throw Failure("mic level") }
        try expect(!level.isEnabled, "a level with no microphone")
        clip.refresh(Checks.clip, length: 30, mic: true, level: 100)
        level.doubleValue = 148
        level.sendAction(level.action, to: level.target)
        try expect(level.isEnabled && asked.last == .level(150), "the level moves in steps of five")
        clip.refresh(Checks.clip, length: 30, mic: true, level: 150)
        try expect(level.integerValue == 150 && ["0", "200"].allSatisfy { ClipMicLevel(rawValue: $0) != nil } &&
                   ["-5", "205", "loud"].allSatisfy { ClipMicLevel(rawValue: $0) == nil }, "level bounds")
        clip.layoutSubtreeIfNeeded()
        guard let picture = clip.bitmapImageRepForCachingDisplay(in: clip.bounds) else { throw Failure("clip") }
        clip.cacheDisplay(in: clip.bounds, to: picture)
        guard let clipPNG = picture.representation(using: .png, properties: [:]) else { throw Failure("clip PNG") }
        try clipPNG.write(to: directory.appendingPathComponent("clip.png"))
        var history = 0, settings = 0
        var outlineRequests: [OutlineMode] = []
        let current = BarDetails(theme: theme, summary: "Halcyon WM  ·  2 displays  ·  10/10 readings",
                                 workspace: "Workspace counts current", policy: "Display kept awake",
                                 login: true, activity: { history += 1 }, setOutline: { outlineRequests.append($0) },
                                 choose: { _ in }, stop: {}, close: {})
        let controls = current.subviews.compactMap { $0 as? NSButton }
        guard let link = controls.first(where: { $0.title == "Activity" }), let callback = link.action
        else { throw Failure("activity entry") }
        try expect(controls.allSatisfy { $0 === link || !$0.frame.intersects(link.frame) }, "activity hit target")
        try expect(link.sendAction(callback, to: link.target) && history == 1, "owner activity action")
        // Retain the qualified standalone render above. When enrolled,
        // the installed Settings app gets an independent clock target.
        let integrated = BarDetails(theme: theme, login: true, activity: { history += 1 },
                                    setOutline: { outlineRequests.append($0) },
                                    openSettings: { settings += 1 }, choose: { _ in }, stop: {}, close: {})
        integrated.layoutSubtreeIfNeeded()
        let integratedControls = integrated.subviews.compactMap { $0 as? NSButton }
        guard let open = integratedControls.first(where: { $0.title == "Halcyon Settings…" }), let action = open.action
        else { throw Failure("settings entry") }
        try expect(integratedControls.allSatisfy { $0 === open || !$0.frame.intersects(open.frame) }, "settings hit target")
        try expect(open.sendAction(action, to: open.target) && settings == 1 && history == 1, "settings only")
        func renderSettings() throws -> Data {
            current.layoutSubtreeIfNeeded()
            // Draw each transparent corner over a fresh, empty destination.
            guard let bitmap = current.bitmapImageRepForCachingDisplay(in: current.bounds)
            else { throw Failure("settings bitmap") }
            current.cacheDisplay(in: current.bounds, to: bitmap)
            guard let png = bitmap.representation(using: .png, properties: [:])
            else { throw Failure("activity menu PNG") }
            return png
        }
        let updated = try renderSettings()
        try updated.write(to: directory.appendingPathComponent("activity-menu.png"))
        guard let toggle = controls.first(where: { $0.title == "Focus outline" }) as? PanelSwitch,
              let change = toggle.action else { throw Failure("outline control") }
        try expect(toggle.on && toggle.accessibilityLabel() == "Focus outline"
            && controls.allSatisfy { $0 === toggle || !$0.frame.intersects(toggle.frame) }, "default and hit area")
        try expect(toggle.sendAction(change, to: toggle.target) && outlineRequests == [.off] && toggle.on,
                   "owner request waits for persistence")
        current.refresh(outline: .off)
        try expect(!toggle.on, "switch reflects preference")
        let off = try renderSettings()
        guard off != updated
        else { throw Failure("outline control disabled") }
        try off.write(to: directory.appendingPathComponent("outline-off.png"))
        try expect(toggle.sendAction(change, to: toggle.target) && outlineRequests == [.off, .on],
                   "owner can restore default")
        current.refresh(outline: .on)
        try expect(try renderSettings() == updated, "switch round trip")
        let available = Bank(slots: [], canNavigate: true, occupancyFresh: true)
        let sources: [(Bool?, Bank, String, String)] = [
            (true, available, "Halcyon WM", "native"),
            (nil, available, "WM unavailable", "disconnected"),
            (false, available, "WM unavailable", "absent"),
            (false, available.stale, "WM unavailable", "stale")
        ]
        for (native, bank, expected, name) in sources {
            menu.refresh(bank: bank, native: native, displays: 2, readings: 10, policy: "Display kept awake")
            let labels = menu.subviews.compactMap { $0 as? NSTextField }
            let matching = labels.filter { $0.stringValue.hasPrefix(expected + "  ·  2 displays") }
            try expect(matching.count == 1 && matching[0].intrinsicContentSize.width <= matching[0].frame.width,
                       "manager source live, absent, stale and fitted")
            let health = bank.canNavigate && native == true ? "Workspace counts current" : "Workspace data stale"
            try expect(labels.contains { $0.stringValue.hasPrefix(health) }, "source and freshness agree")
            menu.layoutSubtreeIfNeeded()
            menu.cacheDisplay(in: menu.bounds, to: image)
            guard let shot = image.representation(using: .png, properties: [:]) else { throw Failure("source PNG") }
            try shot.write(to: directory.appendingPathComponent("source-\(name).png"))
        }
        for option in DesktopTheme.allCases {
            let button = menu.subviews.compactMap { $0 as? NSButton }.first { $0.title == option.name }
            // Direct target/action invocation in a detached view. No system event or preference.
            guard let button, let action = button.action else { throw Failure("missing theme") }
            try expect(button.sendAction(action, to: button.target) && selection == option, "theme action")
        }
        let view = MemoryCard(size: .init(width: 446, height: 584), palette: PanelPalette(theme), close: {})
        view.present(list)
        for filename in ["memory", "confirm"] {
            if filename == "confirm" { view.displayChoice(list.rows[0], application: true) }
            view.layoutSubtreeIfNeeded()
            guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
                throw Failure("memory bitmap")
            }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            guard let png = bitmap.representation(using: .png, properties: [:]) else { throw Failure("memory PNG") }
            try png.write(to: directory.appendingPathComponent(filename + ".png"))
            // Reuse the same table and decision view. Test both palette
            // directions without acquiring a real ticket or changing order.
            func repaint(_ next: DesktopTheme) throws -> Data {
                view.apply(PanelPalette(next))
                view.layoutSubtreeIfNeeded()
                guard let frame = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
                    throw Failure("memory repaint")
                }
                view.cacheDisplay(in: view.bounds, to: frame)
                guard let bytes = frame.representation(using: .png, properties: [:]) else {
                    throw Failure("memory repaint PNG")
                }
                return bytes
            }
            let other: DesktopTheme = theme == .mocha ? .storm : .mocha
            try expect(try repaint(other) != png, "memory card kept previous colors")
            try expect(try repaint(theme) == png, "memory card lost its original state")
        }
        guard let scroll = view.subviews.compactMap({ $0 as? NSScrollView }).first,
              let table = scroll.documentView as? NSTableView else { throw Failure("memory table") }
        let replacement = entry(777, "New leader", 3500)
        var next = list.rows
        next[5] = replacement
        view.present(Footprints(next))
        view.layoutSubtreeIfNeeded()
        let fields = table.view(atColumn: 0, row: 0, makeIfNecessary: false)?.subviews.compactMap {
            ($0 as? NSTextField)?.stringValue
        } ?? []
        try expect(fields.contains("New leader") && fields.contains("PID 777"), "stale controls after reordering")
        view.present(Footprints([replacement]))
        view.layoutSubtreeIfNeeded()
        try expect(table.numberOfRows == 1, "missing row retirement")
        view.stop()
        try expect(app.windows.allSatisfy { !$0.isVisible }, "visible surface")
    }
}
