import AppKit
import Darwin
import HalcyonUI

@MainActor
package final class MemoryCard: NSView, NSTableViewDataSource, NSTableViewDelegate {
    private var palette: PanelPalette
    private lazy var title = palette.label("Memory", 15, .semibold, tint: palette.titleText)
    private lazy var subtitle = palette.label("Reading memory use…", 12, tint: palette.muted)
    private lazy var heading = palette.label("PROCESS", 10.5, .semibold, tint: palette.muted)
    private lazy var metric = palette.label("MEMORY  ↓", 10.5, .semibold, tint: palette.accent)
    private lazy var pause = PanelButton("Pause", palette)
    private lazy var dismiss = PanelButton("✕", palette)
    private let scroll = NSScrollView()
    private let table = FootprintTable()
    private let column = NSTableColumn(identifier: .init("memoryColumn"))
    private lazy var footer = palette.label("", 11.5, tint: palette.muted)
    private lazy var marker = SelectorView(theme: palette.theme, direction: .right, size: 22)
    private lazy var prompt = palette.label("", 14, .semibold)
    private lazy var caution = palette.label("", 12, tint: palette.muted)
    private lazy var cancel = PanelButton("Cancel", palette, role: .selected)
    private lazy var graceful = PanelButton("Quit", palette)
    private lazy var force = PanelButton("Force Quit", palette, role: .destructive)
    private let closePanel: () -> Void
    private let onSample: () -> Void
    private var timer: DispatchSourceTimer?
    private var latest = Footprints([])
    private var pending: EndRequest?
    private var checking: MemoryRow.Identity?
    private var verification = 0
    private var paused = false
    private var sampling = false
    private var generation: UInt64 = 0
    private var noticeUntil: UInt64 = 0
    private var decisionUntil: UInt64 = 0
    private var touched: UInt64 = 0
    private var icons: [MemoryRow.Identity: NSImage] = [:]
    private var live = false
    var tracking = false
    private var now: UInt64 { clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) }
    private var canAct: Bool { live && window?.isVisible == true && window?.ignoresMouseEvents == false }
    private var confirming: Bool { !prompt.isHidden }

    package static func frame(rail: CGRect, screen: CGRect, anchor: CGFloat) -> CGRect {
        let width = min(446, screen.width - 20)
        let rows = min(10, max(3, floor((screen.height - 181) / 46)))
        let height = 124 + rows * 46
        let x = min(max(rail.minX + anchor - width / 2, screen.minX + 10), screen.maxX - width - 10)
        return CGRect(x: round(x), y: rail.minY - height - 7, width: width, height: height)
    }

    package init(size: CGSize, palette: PanelPalette = PanelPalette(),
                 onSample: @escaping () -> Void = {}, close: @escaping () -> Void) {
        self.palette = palette
        self.onSample = onSample
        closePanel = close
        super.init(frame: CGRect(origin: .zero, size: size))
        appearance = palette.appearance
        for view in [title, subtitle, heading, metric, pause, dismiss, scroll, footer, prompt, caution,
                     cancel, marker, graceful, force] { addSubview(view) }
        pause.actionBlock = { [weak self] in self?.toggle() }
        dismiss.actionBlock = { [weak self] in self?.closePanel() }
        dismiss.setAccessibilityLabel("Close memory panel")
        dismiss.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        cancel.actionBlock = { [weak self] in self?.cancelRequest() }
        graceful.actionBlock = { [weak self] in self?.submit(.quit) }
        force.actionBlock = { [weak self] in self?.submit(.force) }
        metric.alignment = .right
        metric.toolTip = "Physical footprint, largest first. Bars are relative to the largest process."
        table.headerView = nil
        table.rowHeight = 46
        table.intercellSpacing = .zero
        table.backgroundColor = .clear
        table.selectionHighlightStyle = .none
        table.allowsColumnReordering = false
        table.allowsColumnResizing = false
        table.style = .plain
        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.addTableColumn(column)
        table.dataSource = self
        table.delegate = self
        table.setAccessibilityLabel("Processes by physical memory, largest first")
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.horizontalScrollElasticity = .none
        scroll.documentView = table
        showDecision(false)
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled),
                                                name: NSScrollView.didLiveScrollNotification, object: scroll)
    }

    required init?(coder: NSCoder) { nil }
    override public var isFlipped: Bool { true }

    // Repaint only. Never replace the table, reorder rows, restart an
    // expiry timer or capture a new process identity during a confirmation.
    package func apply(_ next: PanelPalette) {
        guard palette.theme != next.theme else { return }
        palette = next
        appearance = next.appearance
        title.textColor = next.titleText
        prompt.textColor = next.text
        marker.point(at: CGPoint(x: 25, y: cancel.frame.midY - 1), theme: next.theme)
        for label in [subtitle, heading, footer, caution] { label.textColor = next.muted }
        metric.textColor = next.accent
        for button in [pause, dismiss, cancel] { button.apply(next) }
        graceful.apply(next)
        force.apply(next)
        table.enumerateAvailableRowViews { view, _ in
            (view.view(atColumn: 0) as? FootprintCell)?.apply(next)
        }
        needsDisplay = true
    }

    package func start() {
        guard !live, window?.isVisible == true else { return }
        live = true
        touched = now
        let source = DispatchSource.makeTimerSource(queue: .main)
        source.setEventHandler { [weak self] in self?.tick() }
        source.schedule(deadline: .now() + 2, repeating: .seconds(2), leeway: .milliseconds(120))
        timer = source
        source.resume()
        refresh()
    }

    package func stop() {
        live = false
        timer?.cancel()
        timer = nil
        generation &+= 1
        pending = nil
        checking = nil
        latest = Footprints([])
        icons.removeAll()
        table.reloadData()
    }

    @objc private func scrolled() { touched = now }

    private func tick() {
        guard live else { return }
        if now - touched >= 180_000_000_000 { closePanel(); return }
        if confirming && now >= decisionUntil {
            cancelRequest()
            notify("Confirmation expired. Choose a process again.")
        }
        if !confirming && now >= noticeUntil { idleMessage() }
        guard window?.occlusionState.contains(.visible) == true else { return }
        refresh()
    }

    private func refresh() {
        guard live, !sampling, !confirming, !tracking, !paused || checking != nil else { return }
        sampling = true
        onSample()
        let session = generation
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let snapshot = Footprints.sample()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.sampling = false
                guard self.live, self.generation == session, !self.confirming, !self.tracking else { return }
                guard let snapshot else {
                    self.notify("Memory data unavailable. Retrying…")
                    return
                }
                self.present(snapshot)
            }
        }
    }

    // Presentation is shared with offscreen qualification. A detached view
    // cannot authorize an operation, start a timer or inspect application icons.
    package func present(_ snapshot: Footprints) {
        let prior = latest
        latest = snapshot
        let missing = snapshot.unavailable > 0 ? " · \(snapshot.unavailable) unavailable" : ""
        let summary = "\(snapshot.rows.count)\(snapshot.truncated ? "+" : "") processes · Physical footprint" + missing
        if subtitle.stringValue != summary { subtitle.stringValue = summary }
        if prior.rows.count != snapshot.rows.count { table.noteNumberOfRowsChanged() }
        // Rebind visible controls in place. The table will ask for the
        // current rows as it scrolls. No offscreen cell is materialized.
        table.enumerateAvailableRowViews { [self] view, index in
            guard snapshot.rows.indices.contains(index),
                  let cell = view.view(atColumn: 0) as? FootprintCell else { return }
            let row = snapshot.rows[index]
            if prior.rows.indices.contains(index), prior.rows[index] == row,
               prior.rows.first?.footprint == snapshot.rows.first?.footprint { return }
            bind(cell, row: row)
        }
        if let id = checking {
            verification += 1
            if snapshot.rows.contains(where: { $0.id == id }) {
                if verification >= 3 {
                    notify("\(id.name) is still running.")
                    checking = nil
                }
            } else {
                // Missing from a snapshot is not proof of termination. ESRCH
                // from a separate metadata lookup or a new lifetime is.
                if Footprints.exited(id) {
                    notify("\(id.name) ended.")
                    checking = nil
                } else if verification >= 3 {
                    notify("Couldn’t verify exit of \(id.name).")
                    checking = nil
                }
            }
        }
        if now >= noticeUntil { idleMessage() }
    }

    private func idleMessage() {
        let message = paused ? "Paused  ·  Resume to refresh the ranking." :
            "Largest first  ·  Locked processes are read-only."
        if footer.stringValue != message { footer.stringValue = message }
    }

    private func notify(_ text: String) {
        footer.stringValue = text
        noticeUntil = now + 6_000_000_000
    }

    private func toggle() {
        guard live, !confirming else { return }
        touched = now
        paused.toggle()
        pause.title = paused ? "Resume" : "Pause"
        pause.needsDisplay = true
        generation &+= 1
        noticeUntil = 0
        idleMessage()
        if !paused { refresh() }
    }

    func review(_ id: MemoryRow.Identity) {
        guard canAct, !confirming, let row = latest.rows.first(where: { $0.id == id }), row.controllable
        else { return }
        touched = now
        guard let ticket = EndRequest(row) else {
            notify("Can’t verify identity or access. Nothing sent.")
            refresh()
            return
        }
        generation &+= 1
        pending = ticket
        decisionUntil = now + 30_000_000_000
        displayChoice(row, application: ticket.isApplication)
    }

    // Formatting alone does not create a ticket or authorize a live control.
    package func displayChoice(_ row: MemoryRow, application: Bool) {
        prompt.stringValue = "End \(row.id.name)?"
        prompt.toolTip = row.id.name
        caution.stringValue = "PID \(row.id.pid)  ·  \(row.size)  ·  Unsaved work may be lost."
        graceful.title = application ? "Quit" : "Stop"
        graceful.toolTip = application ? "Ask the application to quit" : "Request termination (SIGTERM)"
        force.toolTip = "Stop immediately without saving (SIGKILL)"
        showDecision(true)
    }

    private func showDecision(_ show: Bool) {
        title.stringValue = show ? "End process" : "Memory"
        [cancel, marker, graceful, force, prompt, caution].forEach { $0.isHidden = !show }
        footer.isHidden = show
        pause.isHidden = show
        pause.isEnabled = !show
        let visible = table.rows(in: table.visibleRect)
        for offset in 0..<visible.length {
            let index = visible.location + offset
            (table.view(atColumn: 0, row: index, makeIfNecessary: false) as? FootprintCell)?.allowReview(!show)
        }
        needsLayout = true
        needsDisplay = true
    }

    private func cancelRequest() {
        touched = now
        pending = nil
        showDecision(false)
        refresh()
    }

    private func submit(_ choice: EndRequest.Choice) {
        guard canAct, let request = pending else { return }
        pending = nil
        touched = now
        showDecision(false)
        switch request.submit(choice) {
        case .submitted:
            checking = request.row.id
            verification = 0
            notify("Request sent to \(request.row.id.name). Checking exit…")
        case .changed: notify("That process changed. Nothing sent.")
        case .denied: notify("macOS declined the request.")
        case .expired, .alreadySent: notify("Confirmation expired. Choose a process again.")
        }
        refresh()
    }

    package func numberOfRows(in tableView: NSTableView) -> Int { latest.rows.count }
    package func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }

    package func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row index: Int) -> NSView? {
        guard latest.rows.indices.contains(index) else { return nil }
        let row = latest.rows[index]
        let key = NSUserInterfaceItemIdentifier("footprint")
        let cell = tableView.makeView(withIdentifier: key, owner: nil) as? FootprintCell ?? FootprintCell(palette: palette)
        cell.identifier = key
        cell.apply(palette)
        bind(cell, row: row)
        return cell
    }

    private func bind(_ cell: FootprintCell, row: MemoryRow) {
        if live && icons[row.id] == nil && icons.count < 24,
           let app = NSRunningApplication(processIdentifier: row.id.pid), app.activationPolicy == .regular,
           let icon = app.icon { icons[row.id] = icon }
        cell.configure(row, peak: latest.rows.first?.footprint ?? 1, icon: icons[row.id], parent: self)
        cell.allowReview(!confirming)
    }

    override public func layout() {
        super.layout()
        let width = bounds.width
        title.frame = CGRect(x: 36, y: 6, width: width - 172, height: 24)
        subtitle.frame = CGRect(x: 18, y: 39, width: width - 26, height: 18)
        dismiss.frame = CGRect(x: width - 39, y: 5, width: 28, height: 26)
        pause.frame = CGRect(x: width - 117, y: 5, width: 70, height: 26)
        heading.frame = CGRect(x: 18, y: 66, width: 145, height: 16)
        metric.frame = CGRect(x: width - 192, y: 66, width: 101, height: 16)
        let end = bounds.height - (confirming ? 128 : 36)
        scroll.frame = CGRect(x: 0, y: 88, width: width, height: end - 88)
        column.width = scroll.contentSize.width
        footer.frame = CGRect(x: 18, y: end + 9, width: width - 36, height: 18)
        prompt.frame = CGRect(x: 18, y: end + 15, width: width - 36, height: 19)
        caution.frame = CGRect(x: 43, y: end + 44, width: width - 85, height: 18)
        cancel.frame = CGRect(x: 40, y: end + 78, width: 100, height: 32)
        marker.point(at: CGPoint(x: 25, y: cancel.frame.midY - 1), theme: palette.theme)
        graceful.frame = CGRect(x: width - 220, y: end + 78, width: 84, height: 32)
        force.frame = CGRect(x: width - 126, y: end + 78, width: 108, height: 32)
    }

    override public func draw(_ dirtyRect: NSRect) {
        palette.drawPanel(bounds)
        palette.band(bounds, title: "", icon: "memorychip", reserve: 122)
        if confirming {
            let strip = CGRect(x: 16, y: bounds.maxY - 90, width: bounds.width - 32, height: 28)
            palette.warning.withAlphaComponent(0.094).setFill()
            strip.fill()
            palette.warning.setFill()
            CGRect(x: strip.minX, y: strip.minY, width: 3, height: strip.height).fill()
            Paint.icon("exclamationmark.triangle", CGRect(x: 24, y: strip.midY - 7, width: 14, height: 14),
                       palette.warning)
            palette.stripes(at: CGPoint(x: strip.maxX - 17, y: strip.maxY - 4), tint: palette.warning)
        }
        palette.line.withAlphaComponent(0.69).setFill()
        for y in [87, bounds.height - (confirming ? 128 : 36)] {
            NSRect(x: 16, y: y, width: bounds.width - 32, height: 1).fill()
        }
    }
}
