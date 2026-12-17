import AppKit

/// Semantic, two-line component shared by inline lists and ephemeral notices.
/// App-specific policy picks the text. The same values drive VoiceOver and paint.
package struct StatusItem: Equatable, Sendable {
    package enum Tone: Sendable { case neutral, positive, caution, critical }
    package let symbol, title, detail: String
    package let trailing: String?
    package let tone: Tone

    package init(symbol: String, title: String, detail: String, trailing: String? = nil, tone: Tone = .neutral) {
        self.symbol = symbol
        self.title = title
        self.detail = detail
        self.trailing = trailing
        self.tone = tone
    }

    var description: String { [title, detail, trailing].compactMap { $0 }.joined(separator: ". ") }
}

extension PanelPalette {
    package func tint(_ tone: StatusItem.Tone) -> NSColor {
        switch tone {
        case .neutral: accent
        case .positive: .ink(theme.colors.green)
        case .caution: warning
        case .critical: negative
        }
    }
}

@MainActor
package final class StatusRow: NSView {
    private var palette: PanelPalette
    private var item: StatusItem?
    private var separator = false

    package init(palette: PanelPalette) {
        self.palette = palette
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        isHidden = true
    }

    required init?(coder: NSCoder) { nil }
    override public var isFlipped: Bool { true }

    package func show(_ next: StatusItem?, palette: PanelPalette, separator: Bool = false) {
        guard item != next || self.separator != separator || self.palette.theme != palette.theme else { return }
        self.palette = palette
        self.separator = separator
        item = next
        setAccessibilityLabel(next?.description)
        setAccessibilityValue(next?.description)
        isHidden = next == nil
        needsDisplay = true
    }

    override public func draw(_ dirtyRect: NSRect) {
        guard let item else { return }
        let color = palette.tint(item.tone)
        let iconBox = CGRect(x: 0, y: bounds.midY - 16, width: 32, height: 32)
        if item.tone == .critical || item.tone == .caution {
            color.withAlphaComponent(0.088).setFill()
            bounds.insetBy(dx: 0, dy: 3).fill()
            color.setFill()
            CGRect(x: bounds.minX, y: 3, width: 3, height: bounds.height - 6).fill()
            palette.stripes(at: CGPoint(x: bounds.maxX - 18, y: bounds.maxY - 8), tint: color)
        }
        Paint.icon(item.symbol, iconBox.insetBy(dx: 7.5, dy: 7.5), color)
        let leading: CGFloat = 37
        let space = bounds.width - leading
        let reserved: CGFloat = item.trailing == nil ? 0 : 70
        Paint.text(item.title, CGRect(x: leading, y: bounds.midY - 19, width: max(0, space - reserved), height: 20),
                   13.5, palette.text, weight: .semibold)
        Paint.text(item.detail, CGRect(x: leading, y: bounds.midY + 1, width: space - (item.tone == .critical || item.tone == .caution ? 20 : 0), height: 18),
                   12, palette.muted, weight: .regular)
        if let trailing = item.trailing {
            Paint.text(trailing, CGRect(x: bounds.maxX - reserved, y: bounds.midY - 19, width: reserved, height: 20),
                       11.5, palette.muted, weight: .regular, align: .right, digits: true)
        }
        if separator {
            palette.line.withAlphaComponent(0.5).setFill()
            CGRect(x: leading, y: bounds.maxY - 1, width: space, height: 1).fill()
        }
    }
}
