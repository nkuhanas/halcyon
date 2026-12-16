import AppKit
import HalcyonAppearance
import HalcyonActivity
import HalcyonUI

extension ActivityLine {
    func presentation(time: String? = nil) -> StatusItem {
        let tone: StatusItem.Tone = switch item.level {
        case .error, .crash: .critical
        case .warning: .caution
        case .info: repaired ? .positive : .neutral
        }
        return StatusItem(symbol: symbol, title: title, detail: detail, trailing: time, tone: tone)
    }
}

@MainActor
package final class BannerView: NSView {
    package static let size = CGSize(width: 360, height: 70)
    private let row: StatusRow
    private var palette: PanelPalette

    package init(_ event: ActivityLine, theme: DesktopTheme) {
        palette = PanelPalette(theme)
        row = StatusRow(palette: palette)
        super.init(frame: CGRect(origin: .zero, size: Self.size))
        appearance = NSAppearance(named: .darkAqua)
        row.frame = bounds.insetBy(dx: 16, dy: 0)
        addSubview(row)
        apply(event, theme: theme)
    }

    package func apply(_ event: ActivityLine, theme: DesktopTheme) {
        if palette.theme != theme {
            palette = PanelPalette(theme)
            needsDisplay = true
        }
        row.show(event.presentation(), palette: palette)
    }

    required init?(coder: NSCoder) { nil }
    override public func draw(_ dirtyRect: NSRect) { palette.drawPanel(bounds) }
}

@MainActor
package final class ActivityCard: NSView {
    private let scope = ViewScope()
    private let inbox: Inbox
    private var palette: PanelPalette
    private let recent, issues, close, newer, older, mute: PanelButton
    private let slots: [StatusRow]
    private let format = DateFormatter()
    private let clock: () -> Date
    private var state = Snapshot()
    private var lines = [ActivityLine]()
    private var offset = 0
    private var issuesOnly = false
    private var scroll: CGFloat = 0

    private struct Snapshot: Equatable {
        var timeline = Timeline()
        var muted = false
        var subscribed = false
    }

    private static let header: CGFloat = 58
    private static let height: CGFloat = 57
    private static let footer: CGFloat = 52

    package static func size(available: CGSize) -> CGSize? {
        guard available.width.isFinite, available.height.isFinite, available.width >= 376, available.height >= 224 else {
            return nil
        }
        let rows = floor(min(6, (available.height - header - footer) / height))
        return CGSize(width: min(420, available.width), height: header + height * rows + footer)
    }

    package init(size: CGSize, theme: DesktopTheme, inbox: Inbox, zone: TimeZone = .current,
                 clock: @escaping () -> Date = Date.init, dismiss: @escaping () -> Void) {
        precondition(Self.size(available: size) == size)
        let p = PanelPalette(theme)
        self.palette = p
        self.inbox = inbox
        self.clock = clock
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = zone
        recent = PanelButton("Recent", p)
        issues = PanelButton("Issues", p)
        close = PanelButton("✕", p)
        newer = PanelButton("‹", p)
        older = PanelButton("›", p)
        mute = PanelButton("Mute alerts", p)
        slots = (0..<Int((size.height - Self.header - Self.footer) / Self.height)).map { _ in StatusRow(palette: p) }
        super.init(frame: CGRect(origin: .zero, size: size))
        appearance = NSAppearance(named: .darkAqua)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Halcyon activity")
        let w = size.width
        func button(_ view: PanelButton, x: CGFloat, y: CGFloat, width: CGFloat,
                    label: String, action: @escaping () -> Void) {
            view.frame = CGRect(x: x, y: y, width: width, height: 27)
            view.setAccessibilityLabel(label)
            view.actionBlock = action
            addSubview(view)
            scope.onClose { [weak view] in view?.actionBlock = nil }
        }
        button(recent, x: w - 192, y: 15, width: 64, label: "Recent activity") { [weak self] in self?.filter(false) }
        button(issues, x: w - 124, y: 15, width: 62, label: "Issues only") { [weak self] in self?.filter(true) }
        button(close, x: w - 44, y: 15, width: 27, label: "Close activity", action: dismiss)
        for (index, slot) in slots.enumerated() {
            slot.frame = CGRect(x: 18, y: Self.header + Self.height * CGFloat(index), width: w - 36, height: Self.height)
            addSubview(slot)
        }
        let y = size.height - 39
        button(mute, x: 18, y: y, width: 114, label: "Mute alerts") { [weak inbox] in
            guard let inbox else { return }
            inbox.setMuted(!inbox.muted)
        }
        mute.toolTip = "Pause Halcyon banners until you resume them or the bar restarts. Logging stays on."
        button(newer, x: w - 82, y: y, width: 30, label: "Newer activity") { [weak self] in self?.page(-1) }
        button(older, x: w - 48, y: y, width: 30, label: "Older activity") { [weak self] in self?.page(1) }
        for view in [older, newer] { view.font = NSFont.systemFont(ofSize: 21, weight: .medium) }
        inbox.setPresented(true)
        scope.onClose { [weak inbox] in inbox?.setPresented(false) }
        scope.bind({ Snapshot(timeline: inbox.timeline, muted: inbox.muted, subscribed: inbox.subscribed) }) {
            [weak self] state in
            self?.update(state)
        }
    }

    required init?(coder: NSCoder) { nil }
    override public var isFlipped: Bool { true }

    package func stop() { scope.close() }

    package func apply(_ theme: DesktopTheme) {
        guard scope.isActive, palette.theme != theme else { return }
        palette = PanelPalette(theme)
        render()
    }

    private func update(_ next: Snapshot) {
        // Keep an older page stable when new rows arrive. Page one follows live.
        let anchor = offset > 0 && offset < lines.count ? lines[offset].id : nil
        state = next
        lines = filtered()
        offset = anchor.flatMap { id in lines.firstIndex { $0.id == id } } ?? 0
        render()
    }

    private func filtered() -> [ActivityLine] {
        if state.timeline.status == .unavailable { return [] }
        return state.timeline.rows.filter { issuesOnly ? $0.issue : !$0.routine }
    }

    private func filter(_ only: Bool) {
        guard scope.isActive else { return }
        issuesOnly = only
        offset = 0
        lines = filtered()
        render()
    }

    private func page(_ step: Int) {
        let next = max(0, offset + slots.count * step)
        guard scope.isActive, next != offset, next < lines.count else { return }
        offset = next
        render()
    }

    override public func scrollWheel(with event: NSEvent) {
        guard event.momentumPhase.isEmpty else { return }
        if event.phase == .began { scroll = 0 }
        let delta = event.scrollingDeltaY
        if delta * scroll < 0 { scroll = 0 }
        scroll += delta
        if abs(scroll) >= (event.hasPreciseScrollingDeltas ? 36 : 1) {
            page(scroll < 0 ? 1 : -1)
            scroll = 0
        }
    }

    private func timestamp(_ line: ActivityLine, now: Date) -> String {
        let when = Date(timeIntervalSince1970: Double(line.item.timeMS) / 1_000)
        guard when <= now.addingTimeInterval(60) else { return "—" }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = format.timeZone
        let template = calendar.isDate(when, inSameDayAs: now) ? "HH:mm:ss" : "MMM d"
        if format.dateFormat != template { format.dateFormat = template }
        return format.string(from: when)
    }

    private func render() {
        let active = NSColor.ink(palette.theme.colors.selection)
        for (button, selected) in [(recent, !issuesOnly), (issues, issuesOnly)] {
            button.apply(palette, fill: selected ? active : palette.surface, ink: selected ? palette.accent : palette.muted)
            button.setAccessibilityValue(selected ? "Selected" : "")
        }
        for button in [close, newer, older, mute] { button.apply(palette) }
        newer.isEnabled = offset > 0
        older.isEnabled = offset + slots.count < lines.count
        mute.title = state.muted ? "Resume alerts" : "Mute alerts"
        mute.setAccessibilityLabel(mute.title)
        let now = clock()
        for (index, slot) in slots.enumerated() {
            let i = offset + index
            if i < lines.count {
                let line = lines[i]
                slot.show(line.presentation(time: timestamp(line, now: now)), palette: palette,
                          separator: i + 1 < lines.count && index + 1 < slots.count)
                slot.toolTip = "Build \(line.row.build)  ·  Session \(line.item.session)"
            } else {
                slot.show(nil, palette: palette)
                slot.toolTip = nil
            }
        }
        setAccessibilityLabel(["Halcyon activity", health, lines.isEmpty ? emptyText : "\(lines.count) events"].joined(separator: ". "))
        needsDisplay = true
    }

    private var health: String {
        switch state.timeline.status {
        case .loading: "Loading"
        case .unavailable: "Unavailable"
        case .incomplete: "History gap"
        case .current: state.subscribed ? "Live" : "Snapshot"
        }
    }

    private var emptyText: String {
        switch state.timeline.status {
        case .loading: "Loading recent activity…"
        case .unavailable: "Activity unavailable. Reopen to retry."
        default: issuesOnly ? "No recent issues" : "No recent activity"
        }
    }

    override public func draw(_ dirtyRect: NSRect) {
        let w = bounds.width, h = bounds.height
        palette.drawPanel(bounds)
        Paint.icon("bell", CGRect(x: 18, y: 19, width: 19, height: 19), palette.accent)
        Paint.text("Activity", CGRect(x: 48, y: 13, width: 110, height: 31), 17, palette.text, weight: .semibold)
        palette.track.setFill()
        for y in [Self.header - 1, h - Self.footer] { CGRect(x: 18, y: y, width: w - 36, height: 1).fill() }
        if lines.isEmpty {
            Paint.text(emptyText, bounds, 14, palette.muted, align: .center)
        }
        let tone: StatusItem.Tone = switch state.timeline.status {
        case .current where state.subscribed: .positive
        case .incomplete, .unavailable: .caution
        default: .neutral
        }
        let color = palette.tint(tone)
        Paint.fill(CGRect(x: 149, y: h - 29, width: 7, height: 7), color, radius: 4)
        Paint.text(health, CGRect(x: 162, y: h - 36, width: w - 299, height: 21), 11.5, palette.muted)
        let range = lines.isEmpty ? "" : "\(offset + 1)–\(min(offset + slots.count, lines.count))"
        Paint.text(range, CGRect(x: w - 141, y: h - 36, width: 50, height: 21), 11.5, palette.muted,
                   align: .right, digits: true)
    }
}
