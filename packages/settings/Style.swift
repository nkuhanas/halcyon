import AppKit
import HalcyonAppearance
import HalcyonUI
import SwiftUI

extension Color {
    init(ink: UInt32) {
        self.init(.sRGB, red: Double(ink >> 16 & 255) / 255,
                  green: Double(ink >> 8 & 255) / 255, blue: Double(ink & 255) / 255)
    }
}

struct Inks {
    let theme: DesktopTheme
    var text: Color { Color(ink: theme.colors.text) }
    var subtle: Color { Color(ink: theme.rooftops.quiet) }
    var track: Color { Color(ink: theme.colors.crust) }
    var line: Color { Color(ink: theme.rooftops.line) }
    var face: Color { Color(ink: theme.rooftops.face) }
    var base: Color { Color(ink: theme.colors.base) }
    var accent: Color { Color(ink: theme.rooftops.selection) }
    var inverse: Color { Color(ink: theme.rooftops.selectedText) }
    var good: Color { Color(ink: theme.colors.green) }
    var warning: Color { Color(ink: theme.rooftops.caution) }
}

struct Paper: NSViewRepresentable {
    let theme: DesktopTheme
    @MainActor final class Stock: NSView {
        var theme = DesktopTheme.standard
        override var isFlipped: Bool { true }
        override func draw(_ dirtyRect: NSRect) { NSBezierPath(rect: bounds).addClip(); PanelPalette(theme).drawPanel(bounds) }
    }
    func makeNSView(context: Context) -> Stock { Stock(frame: .zero) }
    func updateNSView(_ view: Stock, context: Context) {
        if view.theme != theme { view.theme = theme; view.needsDisplay = true }
    }
}

struct PointerMark: NSViewRepresentable {
    let theme: DesktopTheme
    func makeNSView(context: Context) -> SelectorView { SelectorView(theme: theme, direction: .right, size: 24) }
    func updateNSView(_ view: SelectorView, context: Context) {
        view.point(at: CGPoint(x: 12, y: 12), theme: theme)
    }
}

struct Press: ButtonStyle {
    let ink: Inks
    var primary = false
    var quiet = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13, weight: .medium))
            .padding(.horizontal, 14).frame(height: 32)
            .foregroundStyle(primary && enabled ? ink.inverse : ink.text)
            .background(primary && enabled ? ink.accent : quiet ? Color.clear : ink.face)
            .overlay { Rectangle().strokeBorder(primary || quiet ? .clear : ink.line.opacity(0.55)) }
            .opacity(enabled ? (configuration.isPressed ? 0.68 : 1) : 0.48)
            .contentShape(Rectangle())
    }
}

extension View {
    func engraved(_ ink: Inks) -> some View {
        self.background(ink.track.opacity(0.62))
            .overlay { Rectangle().strokeBorder(ink.line.opacity(0.62), lineWidth: 0.75) }
    }
    func captionInk(_ ink: Inks) -> some View {
        self.font(.system(size: 10.5, weight: .semibold)).tracking(1.45).foregroundStyle(ink.subtle)
    }
}

/// Local testing surface. It receives ordinary events inside its bounds only.
/// The pointer and wheel are never captured or persisted.
struct Playground: NSViewRepresentable {
    var theme: DesktopTheme
    @MainActor final class Pad: NSView {
        var theme = DesktopTheme.standard
        private var offset: CGFloat = 0
        private var cursor: CGPoint?
        private var region: NSTrackingArea?
        override var isFlipped: Bool { true }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let region { removeTrackingArea(region) }
            let next = NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow,
                                                              .inVisibleRect], owner: self, userInfo: nil)
            addTrackingArea(next)
            region = next
        }
        override func mouseMoved(with event: NSEvent) {
            cursor = convert(event.locationInWindow, from: nil)
            needsDisplay = true
        }
        override func mouseExited(with event: NSEvent) { cursor = nil; needsDisplay = true }
        override func scrollWheel(with event: NSEvent) {
            let delta = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 7)
            offset = (offset + delta).truncatingRemainder(dividingBy: 56)
            needsDisplay = true
        }
        override func draw(_ dirtyRect: NSRect) {
            NSBezierPath(rect: bounds).addClip()
            let ink = PanelPalette(theme)
            let right = bounds.maxX - 28
            ink.line.setFill()
            let sections = Int(ceil(bounds.height / 14)) + 8
            for i in -sections...sections {
                let y = (bounds.midY + offset + CGFloat(7 * i)).rounded()
                let w: CGFloat = i.isMultiple(of: 8) ? 26 : i.isMultiple(of: 4) ? 17 : 10
                CGRect(x: right - w, y: y, width: w, height: 1).fill()
            }
            ink.selected.setFill()
            NSBezierPath(ovalIn: CGRect(x: right + 7, y: bounds.midY - 2, width: 5, height: 5)).fill()
            if let cursor {
                ink.selected.withAlphaComponent(0.4).setFill()
                CGRect(x: cursor.x, y: 0, width: 1, height: bounds.height).fill()
                CGRect(x: 0, y: cursor.y, width: bounds.width, height: 1).fill()
                ink.selected.setStroke()
                let point = NSBezierPath(ovalIn: CGRect(x: cursor.x-9, y: cursor.y-9, width: 18, height: 18))
                point.lineWidth = 1.5
                point.stroke()
            }
        }
    }
    func makeNSView(context: Context) -> Pad {
        let view = Pad(frame: .zero)
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.group)
        view.setAccessibilityLabel("Pointer test area. Move here or scroll to move the ruler.")
        return view
    }
    func updateNSView(_ view: Pad, context: Context) {
        if view.theme != theme { view.theme = theme; view.needsDisplay = true }
    }
}
