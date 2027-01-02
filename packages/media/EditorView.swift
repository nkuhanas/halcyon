import AppKit
import CaptureMedia
import HalcyonAppearance
import HalcyonUI

@MainActor
struct BarItem {
    let icon, label, key: String
    var swatch: NSColor?
    var trailing = false
    var gap = false
    /// A word instead of an icon, for the one action that writes a file.
    var titled = false
    var icons: (() -> String)?
    var selected: () -> Bool = { false }
    var enabled: () -> Bool = { true }
    let action: () -> Void
}

/// One file with its title, tools, stage and status line. The host owns the
/// window, the clipboard and the decision to close.
@MainActor
package class EditorView: NSView {
    package let file: URL
    /// The files the arrow keys move through. Nil means the rest of its folder.
    package var list: [URL]?
    package var place = "" { didSet { needsDisplay = true } }
    package var theme: DesktopTheme { didSet { repaint() } }
    package private(set) var saving = false
    /// The host hands the copy on and returns what to tell the owner.
    package var onSave: ((SavedCapture) -> String)?
    package var onFailure: (() -> Void)?
    package var onStep: ((_ forward: Bool) -> Void)?
    private var message: String?
    private var controls: [(BarItem, PanelButton)] = []

    static let header: CGFloat = 32, bar: CGFloat = 42, footer: CGFloat = 28
    package static let minimum = CGSize(width: 640, height: 380)

    var stage: NSView { fatalError("Each editor has a stage") }
    /// Shown after the tools on the left, each at its own width.
    var extras: [NSView] { [] }
    var hint: String { "" }
    var note: String { "" }
    package var dirty: Bool { false }
    package func undo() {}
    package func redo() {}
    /// The window is ready to be seen.
    package func begin() {}
    /// The window has moved on to another file, or closed.
    package func close() {}
    func write() async throws -> SavedCapture { throw CaptureIssue.unsupported }

    init(_ file: URL, theme: DesktopTheme) {
        self.file = file
        self.theme = theme
        super.init(frame: CGRect(origin: .zero, size: Self.minimum))
    }
    required init?(coder: NSCoder) { nil }

    package static func open(_ file: URL, theme: DesktopTheme) async throws -> EditorView {
        let kind = file.pathExtension.lowercased()
        if MediaFiles.pictures.contains(kind) { return try await MarkupEditor(file, MarkupEditor.read(file), theme: theme) }
        guard MediaFiles.playable.contains(kind) else { throw CaptureIssue.unsupported }
        return try await TrimEditor(file, Footage.read(file), theme: theme)
    }

    func install(_ items: [BarItem]) {
        addSubview(stage)
        for item in items {
            let button = PanelButton(item.titled ? item.label : "", PanelPalette(theme))
            if !item.titled { button.symbol = item.icon }
            button.swatch = item.swatch
            button.toolTip = item.label + "  " + item.key
            button.setAccessibilityLabel(item.label)
            button.actionBlock = { [weak self] in
                item.action()
                self?.refresh()
            }
            addSubview(button)
            controls.append((item, button))
        }
        extras.forEach(addSubview)
        refresh()
    }

    /// Any edit clears an earlier message, such as "Saved".
    func edited() {
        message = nil
        refresh()
    }

    func refresh() {
        let palette = PanelPalette(theme)
        for (item, button) in controls {
            let on = item.selected()
            if let icons = item.icons { button.symbol = icons() }
            button.isEnabled = item.enabled() && !saving
            button.apply(palette, role: item.titled ? .primary : on ? .selected : .utility)
            button.setAccessibilityValue(on ? "selected" : nil)
        }
        needsDisplay = true
    }

    func repaint() {
        refresh()
        stage.needsDisplay = true
    }

    package func save() {
        guard dirty, !saving else { return }
        saving = true
        message = "Saving…"
        refresh()
        Task {
            do { message = onSave?(try await write()) } catch {
                message = error as? CaptureIssue == .storage ? "Couldn’t save. Check the folder and free space."
                                                             : "Couldn’t save this copy. The original is unchanged."
                onFailure?()
            }
            saving = false
            refresh()
        }
    }

    package func say(_ text: String) {
        message = text
        refresh()
    }

    override package var isFlipped: Bool { true }

    override package func layout() {
        super.layout()
        var left: CGFloat = 12, right = bounds.width - 12
        for (item, button) in controls where !item.trailing {
            if item.gap { left += 12 }
            button.frame = CGRect(x: left, y: Self.header + 7, width: 30, height: 28)
            left += 33
        }
        left += 12
        for view in extras {
            view.frame = CGRect(x: left, y: Self.header + 7, width: view.frame.width, height: 28)
            left = view.frame.maxX + 4
        }
        for (item, button) in controls.reversed() where item.trailing {
            let width: CGFloat = item.titled ? 72 : 30
            right -= width
            button.frame = CGRect(x: right, y: Self.header + 7, width: width, height: 28)
            right -= item.gap ? 12 : 3
        }
        let top = Self.header + Self.bar
        stage.frame = CGRect(x: 0, y: top, width: bounds.width, height: max(0, bounds.height - top - Self.footer))
    }

    override package func draw(_ dirtyRect: NSRect) {
        let palette = PanelPalette(theme)
        NSColor.ink(theme.colors.base).withAlphaComponent(1).setFill()
        bounds.fill()
        NSColor.ink(theme.rooftops.header).setFill()
        CGRect(x: 0, y: 0, width: bounds.width, height: Self.header).fill()
        Paint.text(file.lastPathComponent, CGRect(x: 84, y: 0, width: bounds.width - 168, height: Self.header), 12.5,
                   .ink(theme.rooftops.headerText), weight: .semibold, align: .center)
        NSColor.ink(theme.rooftops.line).setFill()
        CGRect(x: 0, y: Self.header + Self.bar - 1, width: bounds.width, height: 1).fill()
        let foot = CGRect(x: 14, y: bounds.height - Self.footer, width: bounds.width - 28, height: Self.footer)
        let side: CGFloat = 250
        Paint.text(message ?? hint, foot.divided(atDistance: side + 12, from: .maxXEdge).remainder, 12,
                   message == nil ? palette.muted : palette.text)
        Paint.text(place.isEmpty ? note : place + "  ·  " + note, foot.divided(atDistance: side, from: .maxXEdge).slice, 12, palette.muted, align: .right, digits: true)
    }

    override package func keyDown(with event: NSEvent) {
        let plain = event.modifierFlags.intersection([.command, .control, .option]).isEmpty
        if plain, !event.modifierFlags.contains(.shift), [123, 124].contains(event.keyCode) {
            onStep?(event.keyCode == 124)
            return
        }
        let key = event.keyCode == 49 ? "Space" : event.keyCode == 51 ? "⌫" : event.charactersIgnoringModifiers?.uppercased()
        guard plain, let (item, _) = controls.first(where: { $0.0.key == key && !$0.0.key.isEmpty }),
              item.enabled(), !saving else { super.keyDown(with: event); return }
        item.action()
        refresh()
    }
}
