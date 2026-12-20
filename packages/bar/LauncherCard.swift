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

/// The launcher's query field and result list, drawn from the active palette.
@MainActor package final class LauncherCard: NSView {
    package static let size = CGSize(width: 680, height: 464)
    private static let header: CGFloat = 58
    package let field = NSTextField()
    package let list = LauncherList(frame: .zero)
    private var fill = NSColor.clear, line = NSColor.clear
    private var hint = ""

    package init(theme: DesktopTheme) {
        let size = Self.size
        super.init(frame: CGRect(origin: .zero, size: size))
        field.frame = CGRect(x: 22, y: size.height - Self.header + 15, width: size.width - 44, height: 28)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 20)
        field.cell?.usesSingleLineMode = true
        field.cell?.isScrollable = true
        // A query, not prose: no correction, completion, predictions or Writing Tools.
        field.allowsWritingTools = false
        field.isAutomaticTextCompletionEnabled = false
        field.setAccessibilityLabel("Launcher search")
        list.frame = CGRect(x: 8, y: 6, width: size.width - 16, height: size.height - Self.header - 10)
        addSubview(field)
        addSubview(list)
        apply(theme)
    }

    required init?(coder: NSCoder) { nil }

    package func apply(_ theme: DesktopTheme) {
        let palette = PanelPalette(theme)
        fill = palette.surface
        line = palette.track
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
        list.highlight = PanelPalette.color(theme.colors.selection)
        placeholder(hint)
        needsDisplay = true
        list.needsDisplay = true
    }

    package func placeholder(_ text: String) {
        hint = text
        field.placeholderAttributedString = NSAttributedString(string: text, attributes: [
            .foregroundColor: list.palette.muted, .font: field.font ?? .systemFont(ofSize: 20)])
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
        Paint.fill(bounds, fill, radius: 14)
        line.setFill()
        NSRect(x: 16, y: bounds.height - Self.header, width: bounds.width - 32, height: 1).fill()
    }
}

@MainActor package final class LauncherList: NSView {
    package var lines: [LauncherLine] = [] { didSet { needsDisplay = true } }
    package var selected = 0 { didSet { needsDisplay = true } }
    package var icon: ((Int) -> NSImage?)?
    package var click: ((Int) -> Void)?
    fileprivate(set) var palette = PanelPalette()
    fileprivate(set) var highlight = NSColor.clear
    private var first = 0
    private let height: CGFloat = 44

    override package var isFlipped: Bool { true }

    override package init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.list)
        setAccessibilityLabel("Results")
    }

    required init?(coder: NSCoder) { nil }

    override package func draw(_ dirtyRect: NSRect) {
        let count = max(1, Int(bounds.height / height))
        if selected < first { first = selected } else if selected >= first + count { first = selected - count + 1 }
        first = max(0, min(first, lines.count - count))
        for (offset, line) in lines.dropFirst(first).prefix(count).enumerated() {
            let frame = CGRect(x: 0, y: CGFloat(offset) * height, width: bounds.width, height: height)
            if first + offset == selected, !line.note { Paint.fill(frame.insetBy(dx: 0, dy: 2), highlight, radius: 9) }
            let mark = CGRect(x: 12, y: frame.midY - 13, width: 26, height: 26)
            if let image = icon?(first + offset) {
                image.draw(in: mark, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            } else if let symbol = line.symbol {
                Paint.icon(symbol, mark.insetBy(dx: 3, dy: 3), palette.muted)
            }
            let detail: CGFloat = line.detail.isEmpty ? 0 : 200
            Paint.text(line.title, CGRect(x: 50, y: frame.minY, width: frame.width - 66 - detail, height: height), 14,
                       line.note ? palette.muted : palette.text, weight: .regular)
            if detail > 0 {
                Paint.text(line.detail, CGRect(x: frame.maxX - 12 - detail, y: frame.minY, width: detail, height: height),
                           12, palette.muted, weight: .regular, align: .right, digits: true)
            }
        }
    }

    override package func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let index = first + Int(point.y / height)
        if lines.indices.contains(index), !lines[index].note { click?(index) }
    }
}
