import AppKit
import CaptureMedia
import HalcyonAppearance
import HalcyonUI
import ImageIO

@MainActor
package final class MarkupEditor: EditorView {
    package private(set) var markup: Markup
    private let canvas = MarkupCanvas()
    /// Shared, so the next picture keeps the tool that is in use.
    private static var choice = (tool: MarkTool.arrow, ink: Ink.red, weight: 2)
    private var tool: MarkTool { get { Self.choice.tool } set { Self.choice.tool = newValue } }
    private var ink: Ink { get { Self.choice.ink } set { Self.choice.ink = newValue } }
    private var weight: Int { get { Self.choice.weight } set { Self.choice.weight = newValue } }
    private let moves: Bool
    /// The frame of a moving picture on show now.
    package private(set) var playing: CGImage?
    private var ended = false

    private static let tools: [(MarkTool, String, String, String)] = [
        (.pen, "pencil.tip", "Draw", "P"), (.arrow, "arrow.up.right", "Arrow", "A"),
        (.box, "rectangle", "Rectangle", "R"), (.oval, "oval", "Oval", "O"), (.redact, "eye.slash", "Redact", "X"),
        (.crop, "crop", "Crop", "C"),
    ]

    /// The tool uses the color and line width.
    private var draws: Bool { ![.redact, .crop].contains(tool) }

    struct Picture: Sendable { let image: CGImage; let moves: Bool }

    @concurrent
    static func read(_ file: URL) async throws -> Picture {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let about = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = about[kCGImagePropertyPixelWidth] as? Int, let height = about[kCGImagePropertyPixelHeight] as? Int,
              (1...30_000).contains(width), (1...30_000).contains(height), width * height <= 250_000_000
        else { throw CaptureIssue.unsupported }
        // Decoded now and turned the way the camera was held, so nothing later needs the file.
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: max(width, height),
        ] as CFDictionary) else { throw CaptureIssue.corrupt }
        let kind = CGImageSourceGetType(source) as String?
        return Picture(image: image, moves: CGImageSourceGetCount(source) > 1 && ["com.compuserve.gif", "public.png"].contains(kind))
    }

    init(_ file: URL, _ picture: Picture, theme: DesktopTheme) {
        markup = Markup(picture.image)
        moves = picture.moves
        super.init(file, theme: theme)
        canvas.editor = self
        var items = Self.tools.map { tool, icon, label, key in
            BarItem(icon: icon, label: label, key: key, selected: { [weak self] in self?.tool == tool },
                    action: { [weak self] in self?.tool = tool })
        }
        for (index, ink) in Ink.allCases.enumerated() {
            items.append(BarItem(icon: "", label: "\(ink)".capitalized, key: "\(index + 1)",
                                 swatch: NSColor(cgColor: ink.color), gap: index == 0,
                                 selected: { [weak self] in self?.ink == ink && self?.draws == true },
                                 enabled: { [weak self] in self?.draws == true },
                                 action: { [weak self] in self?.ink = ink }))
        }
        items.append(BarItem(icon: "lineweight", label: "Line width", key: "W", gap: true,
                             enabled: { [weak self] in self?.draws == true },
                             action: { [weak self] in self.map { $0.weight = $0.weight % 3 + 1 } }))
        items.append(BarItem(icon: "arrow.uturn.backward", label: "Undo", key: "⌘Z", trailing: true,
                             enabled: { [weak self] in self?.markup.canUndo == true }, action: { [weak self] in self?.undo() }))
        items.append(BarItem(icon: "arrow.uturn.forward", label: "Redo", key: "⇧⌘Z", trailing: true,
                             enabled: { [weak self] in self?.markup.canRedo == true }, action: { [weak self] in self?.redo() }))
        items.append(BarItem(icon: "", label: "Save", key: "⌘S", trailing: true, gap: true, titled: true,
                             enabled: { [weak self] in self?.dirty == true }, action: { [weak self] in self?.save() }))
        install(items)
    }
    required init?(coder: NSCoder) { nil }

    override var stage: NSView { canvas }
    override var note: String { Pixels(Int(markup.frame.width), Int(markup.frame.height)).description }
    override var hint: String {
        moves && !markup.canUndo ? "←  →  other files  ·  Drawing or cropping holds this frame"
            : tool == .redact ? "←  →  other files  ·  Drag to black out"
            : tool == .crop ? "←  →  other files  ·  Drag over the part to keep"
                        : "←  →  other files  ·  Drag to draw, \(["thin", "medium", "thick"][weight - 1]) line"
    }
    override package var dirty: Bool { markup.dirty }

    override package func undo() { guard !saving else { return }; markup.undo(); changed() }
    override package func redo() { guard !saving else { return }; markup.redo(); changed() }
    package func add(_ mark: Mark) { guard !saving else { return }; markup.add(mark); changed() }
    private func changed() {
        canvas.needsDisplay = true
        window?.invalidateCursorRects(for: canvas)
        edited()
    }

    override package func begin() {
        guard moves else { return }
        CGAnimateImageAtURLWithBlock(file as CFURL, nil) { [weak self] _, image, stop in
            MainActor.assumeIsolated {
                guard let self, !self.ended else { stop.pointee = true; return }
                self.playing = image
                if !self.markup.canUndo { self.canvas.needsDisplay = true }
            }
        }
    }
    override package func close() { ended = true }

    func start(at point: CGPoint) -> Mark {
        if let playing, !markup.canUndo { markup = Markup(playing) }
        return Mark(tool, ink: ink, width: markup.stroke * CGFloat([1, 2, 4][weight - 1]), at: point)
    }

    override func write() async throws -> SavedCapture {
        let marks = markup.marks
        let files: CaptureFiles
        do { files = try CaptureFiles(beside: file, .edited) } catch { throw CaptureIssue.storage }
        let saved: SavedCapture
        do { saved = try await SavedCapture.save(markup.flattened(), to: files) } catch { files.cleanup(); throw error }
        markup.keep(marks)
        return saved
    }
}

@MainActor
private final class MarkupCanvas: NSView {
    weak var editor: MarkupEditor?
    private var current: Mark?

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { false }
    override func resetCursorRects() { addCursorRect(area, cursor: .crosshair) }

    /// Fit the whole picture. A tiny capture grows to at most twice its pixels.
    private var area: CGRect {
        guard let size = editor?.markup.frame.size else { return .zero }
        let room = bounds.insetBy(dx: 18, dy: 18)
        guard room.width > 0, room.height > 0 else { return .zero }
        let scale = min(room.width / size.width, room.height / size.height, 2)
        let fit = CGSize(width: size.width * scale, height: size.height * scale)
        return CGRect(x: (bounds.midX - fit.width / 2).rounded(), y: (bounds.midY - fit.height / 2).rounded(),
                      width: fit.width, height: fit.height)
    }

    private func pixel(_ event: NSEvent) -> CGPoint {
        let point = convert(event.locationInWindow, from: nil), area = area
        guard let frame = editor?.markup.frame, area.width > 0 else { return .zero }
        // A drag past an edge ends on it, so a redaction can reach the last pixel.
        return CGPoint(x: min(max(frame.minX, frame.minX + (point.x - area.minX) * frame.width / area.width), frame.maxX),
                       y: min(max(frame.minY, frame.minY + (point.y - area.minY) * frame.height / area.height), frame.maxY))
    }

    override func mouseDown(with event: NSEvent) {
        guard let editor, !editor.saving, area.contains(convert(event.locationInWindow, from: nil)) else { return }
        current = editor.start(at: pixel(event))
        needsDisplay = true
    }
    override func mouseDragged(with event: NSEvent) {
        current?.drag(to: pixel(event))
        needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        guard let mark = current else { return }
        current = nil
        editor?.add(mark)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let editor, let context = NSGraphicsContext.current?.cgContext else { return }
        NSColor.ink(editor.theme.colors.crust).withAlphaComponent(1).setFill()
        bounds.fill()
        let area = area, markup = editor.markup, frame = markup.frame
        let shown = markup.canUndo || current != nil ? markup.image : editor.playing ?? markup.image
        context.interpolationQuality = .high
        NSImage(cgImage: shown, size: .zero).draw(in: area, from: CGRect(x: frame.minX, y: markup.size.height - frame.maxY, width: frame.width, height: frame.height),
                                                  operation: .sourceOver, fraction: 1,
                                                         respectFlipped: true, hints: nil)
        context.saveGState()
        context.clip(to: area)
        context.translateBy(x: area.minX, y: area.minY)
        context.scaleBy(x: area.width / frame.width, y: area.height / frame.height)
        context.translateBy(x: -frame.minX, y: -frame.minY)
        for mark in markup.marks { mark.draw(in: context) }
        if let current, current.visible {
            current.draw(in: context)
            if current.tool == .crop {
                // Fades what goes. The edge shows on light and dark pictures.
                let kept = current.frame.integral, line = frame.width / area.width
                context.setFillColor(CGColor(gray: 0, alpha: 0.6))
                context.addRects([frame, kept])
                context.fillPath(using: .evenOdd)
                context.setStrokeColor(CGColor(gray: 1, alpha: 1))
                context.stroke(kept.insetBy(dx: line / 2, dy: line / 2), width: line)
            }
        }
        context.restoreGState()
        NSColor.ink(editor.theme.rooftops.line).setStroke()
        NSBezierPath(rect: area.insetBy(dx: -0.5, dy: -0.5)).stroke()
    }
}
