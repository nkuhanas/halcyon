import AppKit
import HalcyonAppearance
import HalcyonUI

/// What one launcher row shows. The bar decides what it does.
package struct LauncherLine: Equatable {
    package var title: String
    package var detail: String
    package var symbol: String?
    package var note: Bool

    package init(title: String, detail: String = "", symbol: String? = nil, note: Bool = false) {
        (self.title, self.detail, self.symbol, self.note) = (title, detail, symbol, note)
    }
}

/// The launcher's query field and result list, drawn like the bar's other panels.
@MainActor package final class LauncherCard: NSView {
    package static let size = CGSize(width: 680, height: 426)
    /// The sunken query box, below the title band.
    private static let query = CGRect(x: 17, y: 46, width: 646, height: 40)
    package let field = NSTextField()
    package let list = LauncherList(frame: .zero)
    private var style = PanelPalette()
    private var hint = "", title = "Launcher", icon = "magnifyingglass"

    package init(theme: DesktopTheme) {
        let size = Self.size
        super.init(frame: CGRect(origin: .zero, size: size))
        field.frame = CGRect(x: 30, y: 56, width: Self.query.maxX - 42, height: 22)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 16, weight: .medium)
        field.cell?.usesSingleLineMode = true
        field.cell?.isScrollable = true
        // A query, not prose: no correction, completion, predictions or Writing Tools.
        field.allowsWritingTools = false
        field.isAutomaticTextCompletionEnabled = false
        field.setAccessibilityLabel("Launcher search")
        list.frame = CGRect(x: 0, y: 106, width: size.width, height: size.height - 118)
        addSubview(field)
        addSubview(list)
        apply(theme)
    }

    required init?(coder: NSCoder) { nil }
    override package var isFlipped: Bool { true }

    package func apply(_ theme: DesktopTheme) {
        let palette = PanelPalette(theme)
        style = palette
        appearance = palette.appearance
        field.textColor = palette.text
        if let editor = window?.fieldEditor(false, for: field) as? NSTextView {
            editor.insertionPointColor = palette.text
            editor.allowsUndo = true
            editor.isAutomaticSpellingCorrectionEnabled = false
            editor.isContinuousSpellCheckingEnabled = false
            editor.isAutomaticTextReplacementEnabled = false
            editor.isAutomaticTextCompletionEnabled = false
            editor.inlinePredictionType = .no
            editor.writingToolsBehavior = .none
        }
        list.palette = palette
        placeholder(hint)
        needsDisplay = true
    }

    package func placeholder(_ text: String) {
        hint = text
        field.placeholderAttributedString = NSAttributedString(string: text, attributes: [
            // Ivory's muted ink is close to its text ink: fade the hint so it never reads as a typed query.
            .foregroundColor: style.muted.withAlphaComponent(0.62), .font: field.font ?? .systemFont(ofSize: 16)])
    }

    /// The scope, in the title band like every other panel.
    package func title(_ text: String, icon symbol: String) {
        guard text != title || symbol != icon else { return }
        (title, icon) = (text, symbol)
        setNeedsDisplay(CGRect(x: 0, y: 0, width: bounds.width, height: 36))
    }

    /// The bar has no Edit menu, so the query field gets the standard edit shortcuts here.
    override package func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
        let action: Selector? = switch (flags, event.charactersIgnoringModifiers?.lowercased()) {
        case (.command, "a"): #selector(NSText.selectAll(_:))
        case (.command, "c"): #selector(NSText.copy(_:))
        case (.command, "x"): #selector(NSText.cut(_:))
        case (.command, "v"): #selector(NSText.paste(_:))
        case (.command, "z"), ([.command, .shift], "z"): #selector(UndoManager.undo)
        default: nil
        }
        guard let action, let editor = window?.firstResponder as? NSTextView else { return super.performKeyEquivalent(with: event) }
        guard action == #selector(UndoManager.undo) else { return NSApp.sendAction(action, to: editor, from: self) }
        if flags.contains(.shift) { editor.undoManager?.redo() } else { editor.undoManager?.undo() }
        return true
    }

    override package func draw(_ dirtyRect: NSRect) {
        style.drawPanel(bounds)
        style.band(bounds, title: title, icon: icon, reserve: 16)
        _ = style.face(Self.query, .utility, pressed: true)
        style.line.withAlphaComponent(0.72).setFill()
        NSRect(x: 16, y: 96, width: bounds.width - 32, height: 1).fill()
    }
}

/// Results as the Appearance panel lists themes: chamfered faces, and the
/// faceted selector beside the chosen one.
@MainActor package final class LauncherList: NSView {
    package var lines: [LauncherLine] = [] { didSet { reflow() } }
    package var selected = 0 { didSet { reflow() } }
    package var icon: ((Int) -> NSImage?)?
    package var click: ((Int) -> Void)?
    fileprivate(set) var palette = PanelPalette() { didSet { reflow() } }
    private let marker = SelectorView(theme: .standard, direction: .right, size: 24)
    private var first = 0
    private let pitch: CGFloat = 44

    override package var isFlipped: Bool { true }

    override package init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.list)
        setAccessibilityLabel("Results")
        addSubview(marker)
    }

    required init?(coder: NSCoder) { nil }

    override package func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        reflow()
    }

    /// Scroll the selection into view and move the marker beside it.
    private func reflow() {
        let count = max(1, Int(bounds.height / pitch))
        if selected < first { first = selected } else if selected >= first + count { first = selected - count + 1 }
        first = max(0, min(first, lines.count - count))
        let shown = lines.indices.contains(selected) && !lines[selected].note
        marker.isHidden = !shown
        if shown {
            marker.point(at: CGPoint(x: 20, y: CGFloat(selected - first) * pitch + pitch / 2 - 1), theme: palette.theme)
        }
        needsDisplay = true
    }

    override package func draw(_ dirtyRect: NSRect) {
        let count = max(1, Int(bounds.height / pitch))
        for (offset, line) in lines.dropFirst(first).prefix(count).enumerated() {
            let row = CGRect(x: 36, y: CGFloat(offset) * pitch + 4, width: bounds.width - 53, height: pitch - 8)
            guard !line.note else {
                Paint.text(line.title, row.insetBy(dx: 12, dy: 0), 13, palette.muted, weight: .medium)
                continue
            }
            let chosen = first + offset == selected
            let (box, ink) = palette.face(row, chosen ? .selected : .choice)
            let mark = CGRect(x: box.minX + 10, y: box.midY - 11, width: 22, height: 22)
            if let image = icon?(first + offset) {
                image.draw(in: mark, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            } else if let symbol = line.symbol {
                Paint.icon(symbol, mark.insetBy(dx: 2, dy: 2), ink)
            }
            let detail: CGFloat = line.detail.isEmpty ? 0 : 200
            Paint.text(line.title, CGRect(x: box.minX + 42, y: box.minY, width: box.width - 54 - detail, height: box.height),
                       13.5, ink, weight: chosen ? .semibold : .medium)
            if detail > 0 {
                Paint.text(line.detail, CGRect(x: box.maxX - 12 - detail, y: box.minY, width: detail, height: box.height),
                           12.5, chosen ? ink : palette.muted, weight: .medium, align: .right, digits: true)
            }
        }
    }

    override package func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let index = first + Int(point.y / pitch)
        if lines.indices.contains(index), !lines[index].note { click?(index) }
    }
}
