import AppKit
import AVFoundation
import CaptureMedia
import HalcyonAppearance
import HalcyonUI

@MainActor
package final class TrimEditor: EditorView {
    package private(set) var range: TrimRange
    private var kept: TrimRange?
    private(set) var frames: [CGImage] = []
    package private(set) var loading: Task<Void, Never>?
    package let footage: Footage
    var trims: Bool { footage.pixels != nil }
    private(set) var now = 0.0
    private let player: AVPlayer
    private let screen = TrimStage()
    private var observer: Any?
    private var status: NSKeyValueObservation?

    init(_ file: URL, _ footage: Footage, theme: DesktopTheme) {
        self.footage = footage
        range = TrimRange(duration: footage.seconds)
        player = AVPlayer(playerItem: AVPlayerItem(asset: Footage.asset(file)))
        super.init(file, theme: theme)
        player.actionAtItemEnd = .pause
        screen.attach(self, player)
        install([
            BarItem(icon: "play.fill", label: "Play or pause", key: "Space",
                    icons: { [weak self] in self?.playing == true ? "pause.fill" : "play.fill" },
                    action: { [weak self] in self?.toggle() }),
            BarItem(icon: "arrow.right.to.line", label: "Start here", key: "I", gap: true,
                    enabled: { [weak self] in self?.trims == true },
                    action: { [weak self] in self.map { $0.moveStart(to: $0.now) } }),
            BarItem(icon: "arrow.left.to.line", label: "End here", key: "O",
                    enabled: { [weak self] in self?.trims == true },
                    action: { [weak self] in self.map { $0.moveEnd(to: $0.now) } }),
            BarItem(icon: "arrow.counterclockwise", label: "Keep everything", key: "R", trailing: true,
                    enabled: { [weak self] in self?.range.whole == false },
                    action: { [weak self] in self.map { $0.range = TrimRange(duration: $0.footage.seconds); $0.changed() } }),
            BarItem(icon: "", label: "Save", key: "⌘S", trailing: true, gap: true, titled: true,
                    enabled: { [weak self] in self?.dirty == true }, action: { [weak self] in self?.save() }),
        ])
        status = player.observe(\.timeControlStatus) { [weak self] _, _ in
            Task { @MainActor in self?.refresh() }
        }
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self, self.playing else { return }
                self.now = min(time.seconds, self.range.duration)
                self.screen.needsLayout = true
            }
        }
        if trims { loading = Task { [weak self] in await self?.readFrames() } }
    }
    required init?(coder: NSCoder) { nil }

    private func readFrames() async {
        let generator = AVAssetImageGenerator(asset: Footage.asset(file))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 240, height: 240)
        // Close enough to tell the frames apart, loose enough for a long movie.
        let slack = CMTime(seconds: footage.seconds / 24, preferredTimescale: 600)
        (generator.requestedTimeToleranceBefore, generator.requestedTimeToleranceAfter) = (slack, slack)
        for index in 0..<12 where !Task.isCancelled {
            let time = CMTime(seconds: footage.seconds * Double(index) / 12, preferredTimescale: 600)
            guard let image = try? await generator.image(at: time).image else { continue }
            frames.append(image)
            screen.needsLayout = true
        }
    }

    override var stage: NSView { screen }
    override var hint: String { "←  →  other files  ·  " + (trims ? "I  O  set the ends  ·  ,  .  one frame" : "Space plays and pauses") }
    override var note: String {
        range.whole ? Self.clock(range.duration) + (footage.pixels.map { "  ·  " + $0.description } ?? "")
                    : "Keeps \(Self.clock(range.length)) of \(Self.clock(range.duration))"
    }
    override package var dirty: Bool { !range.whole && range != kept }
    private var playing: Bool { player.timeControlStatus != .paused }

    static func clock(_ seconds: Double) -> String {
        let tenths = Int((seconds * 10).rounded())
        return String(format: "%d:%02d.%d", tenths / 600, tenths / 10 % 60, tenths % 10)
    }

    package func moveStart(to seconds: Double) {
        guard trims, !saving else { return }
        range.moveStart(to: seconds)
        seek(range.start)
        changed()
    }
    package func moveEnd(to seconds: Double) {
        guard trims, !saving else { return }
        range.moveEnd(to: seconds)
        seek(range.end)
        changed()
    }
    private func changed() {
        screen.needsLayout = true
        edited()
    }

    func seek(_ seconds: Double) {
        player.pause()
        now = min(max(0, seconds), range.duration)
        // The very end has no frame of its own.
        let shown = min(now, max(0, range.duration - 0.02))
        player.seek(to: CMTime(seconds: shown, preferredTimescale: 60_000), toleranceBefore: .zero, toleranceAfter: .zero)
        screen.needsLayout = true
    }

    private func toggle() {
        guard !playing else { player.pause(); return }
        if now < range.start || now >= range.end - 0.05 { seek(range.start) }
        player.currentItem?.forwardPlaybackEndTime = CMTime(seconds: range.end, preferredTimescale: 60_000)
        player.play()
    }

    override package func begin() { player.play() }

    override package func close() {
        loading?.cancel()
        player.pause()
        if let observer { player.removeTimeObserver(observer) }
        observer = nil
        status = nil
    }

    override package func keyDown(with event: NSEvent) {
        let shift = event.modifierFlags.contains(.shift)
        switch (event.keyCode, event.charactersIgnoringModifiers) {
        case (123, _) where shift: skip(-5)
        case (124, _) where shift: skip(5)
        case (_, ","): seek(now - 1 / 30)
        case (_, "."): seek(now + 1 / 30)
        default: super.keyDown(with: event)
        }
    }

    private func skip(_ seconds: Double) {
        let resume = playing
        seek(now + seconds)
        if resume, now < range.end { player.play() }
    }

    override func write() async throws -> SavedCapture {
        player.pause()
        let wanted = range
        let files: CaptureFiles
        do { files = try CaptureFiles(beside: file, .trimmed) } catch { throw CaptureIssue.storage }
        let saved = try await files.trim(file, to: wanted)
        kept = wanted
        return saved
    }
}

@MainActor
private final class TrimStage: NSView {
    private weak var editor: TrimEditor?
    private let picture = AVPlayerLayer()
    private let strip = TrimStrip()

    func attach(_ editor: TrimEditor, _ player: AVPlayer) {
        self.editor = editor
        wantsLayer = true
        picture.player = player
        picture.videoGravity = .resizeAspect
        layer?.addSublayer(picture)
        strip.editor = editor
        addSubview(strip)
    }

    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        guard let editor else { return }
        layer?.backgroundColor = NSColor.ink(editor.theme.colors.crust).withAlphaComponent(1).cgColor
        strip.needsDisplay = true
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        picture.frame = CGRect(x: 18, y: 14, width: max(0, bounds.width - 36), height: max(0, bounds.height - 110))
        CATransaction.commit()
        strip.frame = CGRect(x: 18, y: bounds.height - 84, width: max(0, bounds.width - 36), height: 76)
        strip.needsDisplay = true
    }
}

/// The whole movie as a strip of frames, with a handle at each end of the kept part.
@MainActor
private final class TrimStrip: NSView {
    private enum Grip { case start, end, playhead }
    private static let handle: CGFloat = 12
    weak var editor: TrimEditor?
    private var grip: Grip?

    override var isFlipped: Bool { true }
    private var track: CGRect { CGRect(x: Self.handle, y: 4, width: max(1, bounds.width - 2 * Self.handle), height: 48) }

    private func x(_ seconds: Double) -> CGFloat {
        guard let editor else { return 0 }
        return track.minX + track.width * seconds / editor.range.duration
    }

    override func mouseDown(with event: NSEvent) {
        guard let editor else { return }
        let point = convert(event.locationInWindow, from: nil)
        let (start, end) = (x(editor.range.start), x(editor.range.end))
        // Handles sit outside the kept part, so they never cover each other.
        if editor.trims, (start - Self.handle - 5...start + 3).contains(point.x) { grip = .start }
        else if editor.trims, (end - 3...end + Self.handle + 5).contains(point.x) { grip = .end }
        else { grip = .playhead }
        move(point.x)
    }
    override func mouseDragged(with event: NSEvent) { move(convert(event.locationInWindow, from: nil).x) }
    override func mouseUp(with event: NSEvent) { grip = nil }

    private func move(_ x: CGFloat) {
        guard let editor, let grip else { return }
        let seconds = Double((x - track.minX) / track.width) * editor.range.duration
        switch grip {
        case .start: editor.moveStart(to: seconds)
        case .end: editor.moveEnd(to: seconds)
        case .playhead: editor.seek(seconds)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let editor else { return }
        let theme = editor.theme, track = track, palette = PanelPalette(theme)
        palette.track.setFill()
        track.fill()
        NSGraphicsContext.saveGraphicsState()
        track.clip()
        let width = track.width / CGFloat(max(1, editor.frames.count))
        for (index, frame) in editor.frames.enumerated() {
            let cell = CGRect(x: track.minX + width * CGFloat(index), y: track.minY, width: width, height: track.height)
            let scale = max(cell.width / CGFloat(frame.width), cell.height / CGFloat(frame.height))
            let size = CGSize(width: CGFloat(frame.width) * scale, height: CGFloat(frame.height) * scale)
            NSGraphicsContext.saveGraphicsState()
            cell.clip()
            NSImage(cgImage: frame, size: .zero).draw(in: CGRect(x: cell.midX - size.width / 2, y: cell.midY - size.height / 2,
                                                                 width: size.width, height: size.height),
                                                      from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            NSGraphicsContext.restoreGraphicsState()
        }
        NSGraphicsContext.restoreGraphicsState()
        let (start, end) = (x(editor.range.start), x(editor.range.end))
        NSColor.ink(theme.colors.crust).withAlphaComponent(0.74).setFill()
        CGRect(x: track.minX, y: track.minY, width: start - track.minX, height: track.height).fill(using: .sourceOver)
        CGRect(x: end, y: track.minY, width: track.maxX - end, height: track.height).fill(using: .sourceOver)
        palette.selectedFill.setFill()
        CGRect(x: start, y: track.minY - 2, width: end - start, height: 2).fill()
        CGRect(x: start, y: track.maxY, width: end - start, height: 2).fill()
        for (edge, icon) in [(start - Self.handle, "chevron.compact.left"), (end, "chevron.compact.right")] {
            let box = CGRect(x: edge, y: track.minY - 2, width: Self.handle, height: track.height + 4)
            guard editor.trims else { break }
            Paint.fill(box, palette.selectedFill, radius: 3)
            Paint.icon(icon, box.insetBy(dx: 2, dy: 16), .ink(theme.rooftops.selectedText))
        }
        let head = x(editor.now)
        NSColor.ink(theme.colors.crust).setFill()
        CGRect(x: head - 2, y: 0, width: 4, height: track.maxY + 5).fill()
        NSColor.ink(theme.colors.text).setFill()
        CGRect(x: head - 1, y: 0, width: 2, height: track.maxY + 5).fill()
        let labels = CGRect(x: track.minX, y: track.maxY + 5, width: track.width, height: 18)
        Paint.text("Start " + TrimEditor.clock(editor.range.start), labels, 11.5, palette.muted, digits: true)
        Paint.text(TrimEditor.clock(editor.now), labels, 11.5, palette.text, weight: .semibold, align: .center, digits: true)
        Paint.text("End " + TrimEditor.clock(editor.range.end), labels, 11.5, palette.muted, align: .right, digits: true)
    }
}

private extension PanelPalette {
    var selectedFill: NSColor { .ink(theme.rooftops.selection) }
}
