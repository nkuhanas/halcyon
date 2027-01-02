import AppKit
import AVFoundation
import CaptureMedia
import HalcyonAppearance
import HalcyonUI

@MainActor
package final class TrimEditor: EditorView {
    package private(set) var slices: Slices
    private var past: [Slices] = []
    private var undone: [Slices] = []
    private var saved: [Slice]?
    private(set) var frames: [CGImage] = []
    package private(set) var loading: Task<Void, Never>?
    package let footage: Footage
    var trims: Bool { footage.pixels != nil }
    private(set) var now = 0.0
    private let player: AVPlayer
    private let screen = TrimStage()
    private let speaker = NSImageView(), level: PanelSlider
    /// The host remembers the owner's last choice.
    package var onVolume: ((Double) -> Void)?
    private var observer: Any?
    private var status: NSKeyValueObservation?

    init(_ file: URL, _ footage: Footage, theme: DesktopTheme) {
        self.footage = footage
        slices = Slices(duration: footage.seconds)
        player = AVPlayer(playerItem: AVPlayerItem(asset: Footage.asset(file)))
        level = PanelSlider("Volume", PanelPalette(theme), to: 1)
        super.init(file, theme: theme)
        player.actionAtItemEnd = .pause
        screen.attach(self, player)
        (speaker.frame.size.width, level.frame.size.width) = (20, 92)
        level.toolTip = "Volume  ↑ ↓"
        level.isEnabled = footage.audio
        level.onChange = { [weak self] in self?.adjust($0) }
        install([
            BarItem(icon: "play.fill", label: "Play or pause", key: "Space",
                    icons: { [weak self] in self?.playing == true ? "pause.fill" : "play.fill" },
                    action: { [weak self] in self?.toggle() }),
            BarItem(icon: "scissors", label: "Start or end a slice here", key: "S", gap: true,
                    enabled: { [weak self] in self?.trims == true }, action: { [weak self] in self?.snip() }),
            BarItem(icon: "trash", label: "Remove this slice", key: "⌫",
                    enabled: { [weak self] in self?.slices.list.isEmpty == false }, action: { [weak self] in self?.remove() }),
            BarItem(icon: "arrow.uturn.backward", label: "Undo", key: "⌘Z", trailing: true,
                    enabled: { [weak self] in self?.past.isEmpty == false }, action: { [weak self] in self?.undo() }),
            BarItem(icon: "arrow.uturn.forward", label: "Redo", key: "⇧⌘Z", trailing: true,
                    enabled: { [weak self] in self?.undone.isEmpty == false }, action: { [weak self] in self?.redo() }),
            BarItem(icon: "arrow.counterclockwise", label: "Keep everything", key: "R", trailing: true,
                    enabled: { [weak self] in self?.slices.list.isEmpty == false },
                    action: { [weak self] in self.map { _ = $0.change(Slices(duration: $0.footage.seconds)) } }),
            BarItem(icon: "", label: "Save", key: "⌘S", trailing: true, gap: true, titled: true,
                    enabled: { [weak self] in self?.dirty == true }, action: { [weak self] in self?.save() }),
        ])
        status = player.observe(\.timeControlStatus) { [weak self] _, _ in
            Task { @MainActor in self?.refresh() }
        }
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self, self.playing else { return }
                self.now = min(time.seconds, self.slices.duration)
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
    override var extras: [NSView] { [speaker, level] }
    override var hint: String {
        trims ? "S  starts or ends a slice  ·  ,  .  one frame  ·  ←  →  other files" : "←  →  other files  ·  Space plays and pauses"
    }
    override var note: String {
        slices.whole ? Self.clock(slices.duration) + (footage.pixels.map { "  ·  " + $0.description } ?? "")
                     : "Keeps \(Self.clock(slices.length)) of \(Self.clock(slices.duration))"
    }
    override package var dirty: Bool { !slices.whole && slices.kept != saved }
    private var playing: Bool { player.timeControlStatus != .paused }

    static func clock(_ seconds: Double) -> String {
        let tenths = Int((seconds * 10).rounded())
        return String(format: "%d:%02d.%d", tenths / 600, tenths / 10 % 60, tenths % 10)
    }

    /// False when there was nothing to change. A drag is one step for undo.
    @discardableResult
    private func change(_ next: Slices, step: Bool = true) -> Bool {
        guard trims, !saving, next != slices else { return false }
        if step { past.append(slices) }
        undone = []
        slices = next
        changed()
        return true
    }
    /// Playback goes on, so slices can be marked while watching.
    private func snip() {
        if playing { now = min(max(0, player.currentTime().seconds), slices.duration) }
        snip(at: now)
    }
    package func snip(at seconds: Double) {
        var next = slices
        next.snip(at: seconds)
        if !change(next), !saving { say("Too close to the edge of a slice, or to the end.") }
    }
    private func remove() {
        guard let index = slices.index(at: now) else { return say("Move the playhead into a slice to remove it.") }
        var next = slices
        next.remove(index)
        change(next)
    }
    @discardableResult
    package func move(_ edge: Slices.Edge, of index: Int, to seconds: Double, step: Bool = true) -> Bool {
        var next = slices
        next.move(edge, of: index, to: seconds)
        guard change(next, step: step) else { return false }
        seek(edge == .start ? slices.list[index].start : slices.list[index].end)
        return true
    }
    override package func undo() {
        guard !saving, let last = past.popLast() else { return }
        undone.append(slices)
        slices = last
        changed()
    }
    override package func redo() {
        guard !saving, let next = undone.popLast() else { return }
        past.append(slices)
        slices = next
        changed()
    }
    private func changed() {
        screen.needsLayout = true
        edited()
    }

    package func seek(_ seconds: Double) {
        player.pause()
        now = min(max(0, seconds), slices.duration)
        // The very end has no frame of its own.
        let shown = min(now, max(0, slices.duration - 0.02))
        player.seek(to: CMTime(seconds: shown, preferredTimescale: 60_000), toleranceBefore: .zero, toleranceAfter: .zero)
        screen.needsLayout = true
    }

    /// From 0 to 1, for playback only. Saved copies keep the movie's own sound.
    package var volume: Double {
        get { Double(player.volume) }
        set { player.volume = Float(min(max(0, newValue), 1)); refresh() }
    }
    private func adjust(_ next: Double) {
        guard footage.audio else { return }
        volume = next
        onVolume?(volume)
    }
    override func refresh() {
        super.refresh()
        let palette = PanelPalette(theme)
        level.apply(palette)
        level.doubleValue = volume
        speaker.image = PanelPalette.symbol(volume > 0 && footage.audio ? "speaker.wave.2.fill" : "speaker.slash.fill", size: 12)
        speaker.contentTintColor = palette.muted
    }

    private func toggle() {
        guard !playing else { player.pause(); return }
        if now >= slices.duration - 0.05 { seek(0) }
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
        case (125, _): adjust(volume - 0.05)
        case (126, _): adjust(volume + 0.05)
        default: super.keyDown(with: event)
        }
    }

    private func skip(_ seconds: Double) {
        let resume = playing
        seek(now + seconds)
        if resume, now < slices.duration { player.play() }
    }

    override func write() async throws -> SavedCapture {
        player.pause()
        let wanted = slices
        let files: CaptureFiles
        do { files = try CaptureFiles(beside: file, .trimmed) } catch { throw CaptureIssue.storage }
        let copy = try await files.trim(file, to: wanted)
        saved = wanted.kept
        return copy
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

/// The whole movie as a strip of frames, with a handle at each end of every slice.
@MainActor
private final class TrimStrip: NSView {
    private enum Grip { case edge(Slices.Edge, Int), playhead }
    private static let handle: CGFloat = 5, margin: CGFloat = 12
    weak var editor: TrimEditor?
    private var grip: Grip?
    private var moved = false

    override var isFlipped: Bool { true }
    private var track: CGRect { CGRect(x: Self.margin, y: 4, width: max(1, bounds.width - 2 * Self.margin), height: 48) }

    private func x(_ seconds: Double) -> CGFloat {
        guard let editor else { return 0 }
        return track.minX + track.width * seconds / editor.slices.duration
    }

    override func mouseDown(with event: NSEvent) {
        guard let editor else { return }
        let point = convert(event.locationInWindow, from: nil)
        moved = false
        // The nearest edge within reach. Where two slices touch, the side of the click decides.
        let edges = shown.enumerated().flatMap { index, slice in
            [(Grip.edge(.end, index), x(slice.end), point.x < x(slice.end)), (.edge(.start, index), x(slice.start), point.x >= x(slice.start))]
        }.filter { editor.trims && abs($0.1 - point.x) <= 7 }
        let near = edges.min { (abs($0.1 - point.x), $0.2 ? 0 : 1) < (abs($1.1 - point.x), $1.2 ? 0 : 1) }
        grip = near?.0 ?? .playhead
        if near == nil { move(point.x) }
    }
    override func mouseDragged(with event: NSEvent) { move(convert(event.locationInWindow, from: nil).x) }
    override func mouseUp(with event: NSEvent) { grip = nil }

    /// Before the first slice, the ends of the movie can be dragged.
    private var shown: [Slice] { editor.map { $0.slices.list.isEmpty ? $0.slices.kept : $0.slices.list } ?? [] }

    private func move(_ x: CGFloat) {
        guard let editor, let grip else { return }
        let seconds = Double((x - track.minX) / track.width) * editor.slices.duration
        switch grip {
        case let .edge(edge, index): if editor.move(edge, of: index, to: seconds, step: !moved) { moved = true }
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
        NSColor.ink(theme.colors.crust).withAlphaComponent(0.74).setFill()
        var left = track.minX
        for slice in shown {
            CGRect(x: left, y: track.minY, width: x(slice.start) - left, height: track.height).fill(using: .sourceOver)
            left = x(slice.end)
        }
        CGRect(x: left, y: track.minY, width: track.maxX - left, height: track.height).fill(using: .sourceOver)
        for slice in shown where editor.trims {
            let box = CGRect(x: x(slice.start), y: track.minY - 2, width: x(slice.end) - x(slice.start), height: track.height + 4)
            palette.selectedFill.setFill()
            CGRect(x: box.minX, y: box.minY, width: box.width, height: 2).fill()
            CGRect(x: box.minX, y: box.maxY - 2, width: box.width, height: 2).fill()
            // Inside the slice, with a gap, so the handles of two that touch stay apart.
            let handle = min(Self.handle, box.width / 2)
            for edge in [box.minX + 0.5, box.maxX - handle - 0.5] {
                Paint.fill(CGRect(x: edge, y: box.minY, width: handle, height: box.height), palette.selectedFill, radius: 2)
            }
        }
        let head = x(editor.now)
        NSColor.ink(theme.colors.crust).setFill()
        CGRect(x: head - 2, y: 0, width: 4, height: track.maxY + 5).fill()
        NSColor.ink(theme.colors.text).setFill()
        CGRect(x: head - 1, y: 0, width: 2, height: track.maxY + 5).fill()
        let count = editor.slices.list.count
        let place = !editor.trims ? "" : count == 0 ? "Everything is kept" : editor.slices.index(at: editor.now).map {
            let slice = editor.slices.list[$0]
            return "Slice \($0 + 1)  ·  \(TrimEditor.clock(slice.start)) – \(TrimEditor.clock(slice.end))"
        } ?? "Not kept"
        let labels = CGRect(x: track.minX, y: track.maxY + 5, width: track.width, height: 18)
        Paint.text(place, labels, 11.5, palette.muted, digits: true)
        Paint.text(TrimEditor.clock(editor.now), labels, 11.5, palette.text, weight: .semibold, align: .center, digits: true)
        Paint.text(count == 0 ? "" : count == 1 ? "1 slice" : "\(count) slices", labels, 11.5, palette.muted, align: .right, digits: true)
    }
}

private extension PanelPalette {
    var selectedFill: NSColor { .ink(theme.rooftops.selection) }
}
