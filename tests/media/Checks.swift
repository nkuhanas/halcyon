import AppKit
import AVFoundation
import CaptureMedia
import HalcyonAppearance
import MediaEditor

struct Failure: Error { let label: String }
func expect(_ result: Bool, _ message: String) throws { if !result { throw Failure(label: message) } }

/// Private synthetic files only. No screen, general clipboard or installed profile.
@main
@MainActor
enum Checks {
    static func main() async {
        setlinebuf(stdout)
        do {
            let args = Array(CommandLine.arguments.dropFirst())
            guard args.isEmpty || args.count == 2 && args[0] == "render" else { throw Failure(label: "usage") }
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
            defer { try? FileManager.default.removeItem(at: folder) }
            try marks()
            try await copies(folder)
            try ranges()
            try await trims(folder)
            try await render(folder, args.isEmpty ? nil : URL(fileURLWithPath: args[1]))
        } catch {
            FileHandle.standardError.write(Data("FAIL · \(error)\n".utf8))
            exit(1)
        }
    }

    static func picture(_ width: Int = 640, _ height: Int = 400) throws -> CGImage {
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.displayP3)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw Failure(label: "context") }
        for index in 0..<40 {
            context.setFillColor(red: CGFloat(index % 7) / 9 + 0.2, green: 0.45, blue: CGFloat(index % 5) / 6 + 0.1, alpha: 1)
            context.fill(CGRect(x: width * index / 40, y: 0, width: width / 40 + 1, height: height))
        }
        guard let image = context.makeImage() else { throw Failure(label: "image") }
        return image
    }

    /// RGB of every pixel, from the top left.
    static func pixels(_ image: CGImage) throws -> [UInt32] {
        var data = [UInt32](repeating: 0, count: image.width * image.height)
        try data.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                                          bytesPerRow: image.width * 4, space: image.colorSpace!,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw Failure(label: "read") }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return data.map { $0 & 0x00ff_ffff }
    }

    static func mark(_ tool: MarkTool, _ from: CGPoint, _ to: CGPoint, ink: Ink = .red) -> Mark {
        var mark = Mark(tool, ink: ink, width: 6, at: from)
        mark.drag(to: to)
        return mark
    }

    static func marks() throws {
        let image = try picture(), before = try pixels(image)
        var markup = Markup(image)
        try expect(!markup.dirty && !markup.canUndo && markup.stroke == 2, "fresh picture")
        markup.add(mark(.box, CGPoint(x: 5, y: 5), CGPoint(x: 5.5, y: 40)))
        try expect(!markup.dirty, "a click with a shape leaves nothing")
        // Drawn first, so the redaction must cover this mark as well as the picture.
        markup.add(mark(.pen, CGPoint(x: 90, y: 60), CGPoint(x: 180, y: 90)))
        markup.add(mark(.redact, CGPoint(x: 200.4, y: 120.7), CGPoint(x: 80.6, y: 40.2)))
        let after = try pixels(markup.flattened())
        for y in 0..<image.height {
            for x in 0..<image.width {
                let inside = (80..<201).contains(x) && (40..<121).contains(y)
                try expect(after[y * image.width + x] == (inside ? 0 : before[y * image.width + x]),
                           "\(x),\(y) \(inside ? "shows through the redaction" : "changed outside it")")
            }
        }
        markup.add(mark(.redact, CGPoint(x: 600, y: 380), CGPoint(x: 640, y: 400)))
        try expect(try pixels(markup.flattened()).last == 0, "a redaction reaches the last pixel")
        markup.undo()
        markup.undo()
        try expect(!markup.redacts && markup.canRedo, "undo")
        markup.redo()
        try expect(markup.redacts && markup.marks.count == 2, "redo")
        markup.add(mark(.arrow, .zero, CGPoint(x: 60, y: 60)))
        try expect(!markup.canRedo, "a new mark ends redo")
        markup.keep(markup.marks)
        try expect(!markup.dirty, "saved")
        markup.undo()
        try expect(markup.dirty, "changed since the save")
        for tool in [MarkTool.pen, .arrow, .box, .oval] {
            var single = Markup(image)
            single.add(mark(tool, CGPoint(x: 100, y: 100), CGPoint(x: 220, y: 180), ink: .white))
            try expect(try pixels(single.flattened()) != before, "\(tool) draws")
        }
        print("PASS · opaque redaction over picture and marks, exact edges, untouched surroundings, shapes, undo, redo and unsaved state")
    }

    static func copies(_ folder: URL) async throws {
        let original = folder.appendingPathComponent("screenshot-1.png")
        let bytes = try ImageCodec.png(picture())
        try bytes.write(to: original)
        guard let editor = try await EditorView.open(original, theme: .storm) as? MarkupEditor else { throw Failure(label: "editor") }
        editor.save()
        try expect(!editor.saving, "nothing to save")
        var saved: [SavedCapture] = []
        editor.onSave = { saved.append($0); return "Saved" }
        for count in 1...2 {
            editor.add(mark(.redact, CGPoint(x: 10 * count, y: 10), CGPoint(x: 90, y: 90)))
            editor.save()
            try await wait { !editor.saving }
            try expect(saved.count == count && !editor.dirty, "save \(count)")
        }
        try expect(saved.map(\.file.lastPathComponent) == ["screenshot-1-edited.png", "screenshot-1-edited-2.png"], "names")
        try expect(try Data(contentsOf: original) == bytes, "the original changed")
        let again = try CaptureFiles(beside: saved[0].file, .edited)
        try (bytes).write(to: again.image)
        try expect(try again.publish(again.image).lastPathComponent == "screenshot-1-edited-3.png", "a copy of a copy")
        again.cleanup()
        try expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 4, "staging left behind")
        print("PASS · copies beside an unchanged original, repeated saves and no leftovers")
    }

    static func wait(_ done: @MainActor () -> Bool) async throws {
        for _ in 0..<1500 where !done() { try await Task.sleep(for: .milliseconds(10)) }
        try expect(done(), "timed out")
    }

    static func ranges() throws {
        var range = TrimRange(duration: 10)
        range.moveEnd(to: 99)
        range.moveStart(to: -3)
        try expect(range.whole, "bounds")
        range.moveStart(to: 4)
        range.moveEnd(to: 1)
        try expect(range.start == 4 && abs(range.end - 4.1) < 1e-9, "the end stays after the start")
        range.moveStart(to: 50)
        try expect(range.start >= 3.99 && range.start < range.end, "the start stays before the end")
        var short = TrimRange(duration: 0.05)
        short.moveStart(to: 1)
        try expect(short.whole, "a movie shorter than the shortest cut")
        print("PASS · trim bounds")
    }

    /// Each frame's brightness is its index, so a kept frame can be identified.
    nonisolated static func movie(_ url: URL, codec: AVVideoCodecType, frames: Int) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: codec, AVVideoWidthKey: 320, AVVideoHeightKey: 180,
            AVVideoCompressionPropertiesKey: [AVVideoMaxKeyFrameIntervalKey: 300],
        ])
        // The receiver can wait forever on a writer that holds back input.
        input.expectsMediaDataInRealTime = true
        let attributes = CVPixelBufferCreationAttributes(pixelFormatType: .init(rawValue: kCVPixelFormatType_32BGRA),
                                                         size: .init(width: 320, height: 180))
        let receiver = writer.inputPixelBufferReceiver(for: input, pixelBufferAttributes: attributes)
        try writer.start()
        writer.startSession(atSourceTime: .zero)
        for index in 0..<frames {
            var pixel = try CVMutablePixelBuffer(attributes)
            let level = UInt32(40 + index * 160 / frames)
            pixel.accessUnsafeMutableRawPlaneBytes { planes in
                planes[0].bytes.bindMemory(to: UInt32.self).update(repeating: 0xff00_0000 | level << 16 | level << 8 | level)
            }
            try await receiver.append(CVReadOnlyPixelBuffer(pixel), with: CMTime(value: Int64(index), timescale: 30))
        }
        writer.endSession(atSourceTime: CMTime(value: Int64(frames), timescale: 30))
        receiver.finish()
        await writer.finishWriting()
        try expect(writer.status == .completed, "fixture movie")
    }

    /// The same movie with a tone, as a recording with Mac audio has.
    nonisolated static func addSound(to movie: URL, as result: URL) async throws {
        let tone = result.deletingPathExtension().appendingPathExtension("m4a")
        try {
            let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
            let file = try AVAudioFile(forWriting: tone, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2])
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 144_000)!
            buffer.frameLength = 144_000
            for channel in 0..<2 {
                for index in 0..<144_000 { buffer.floatChannelData![channel][index] = sinf(Float(index) * 0.06) * 0.3 }
            }
            try file.write(from: buffer)
        }()
        let mix = AVMutableComposition()
        let sources = [(AVURLAsset(url: movie), AVMediaType.video), (AVURLAsset(url: tone), .audio)]
        defer { withExtendedLifetime(sources) {} }
        for (asset, type) in sources {
            guard let source = try await asset.loadTracks(withMediaType: type).first,
                  let track = mix.addMutableTrack(withMediaType: type, preferredTrackID: kCMPersistentTrackID_Invalid)
            else { throw Failure(label: "sound fixture") }
            try track.insertTimeRange(CMTimeRange(start: .zero, duration: CMTime(value: 3, timescale: 1)), of: source, at: .zero)
        }
        guard let export = AVAssetExportSession(asset: mix, presetName: AVAssetExportPresetPassthrough)
        else { throw Failure(label: "sound fixture") }
        try await export.export(to: result, as: .mp4)
        try FileManager.default.removeItem(at: tone)
    }

    static func level(_ image: CGImage) throws -> Int { Int(try pixels(image)[image.width * 90 + 160] & 0xff) }

    static func trims(_ folder: URL) async throws {
        for codec in [AVVideoCodecType.h264, .hevc] {
            let original = folder.appendingPathComponent("recording-\(codec.rawValue).mp4")
            try await movie(original, codec: codec, frames: 90)
            let bytes = try Data(contentsOf: original)
            guard let editor = try await EditorView.open(original, theme: .storm) as? TrimEditor else { throw Failure(label: "editor") }
            defer { editor.close() }
            try expect(!editor.dirty, "nothing trimmed yet")
            var saved: SavedCapture?
            editor.onSave = { saved = $0; return "Saved" }
            editor.moveStart(to: 1)
            editor.moveEnd(to: 2)
            editor.save()
            try await wait { !editor.saving }
            guard let saved else { throw Failure(label: "trim") }
            try expect(saved.file.lastPathComponent == "recording-\(codec.rawValue)-trimmed.mp4" && !editor.dirty, "name")
            try expect(saved.info.pixels == Pixels(320, 180) && abs(saved.info.seconds - 1) < 0.05, "geometry and length")
            try expect(try Data(contentsOf: original) == bytes, "the original changed")
            for at in [0.0, 0.9] {
                let kept = try await level(ImageCodec.frame(saved.file, seconds: at))
                let source = try await level(ImageCodec.frame(original, seconds: 1 + at))
                try expect(abs(kept - source) <= 4, "\(codec.rawValue) frame at \(at): \(kept), not \(source)")
            }
            // Removed footage must be gone, not only hidden by an edit list.
            let asset = AVURLAsset(url: saved.file)
            guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw Failure(label: "track") }
            let type = try await track.load(.formatDescriptions).first?.mediaSubType
            try expect(type == (codec == .hevc ? .hevc : .h264), "the codec stays")
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
            reader.add(output)
            reader.startReading()
            var samples = 0
            while let sample = output.copyNextSampleBuffer() { samples += sample.numSamples }
            try expect((29...32).contains(samples), "\(samples) frames in one second")
        }
        let loud = folder.appendingPathComponent("recording-sound.mp4")
        try await addSound(to: folder.appendingPathComponent("recording-avc1.mp4"), as: loud)
        var range = try await TrimRange(duration: MediaInfo.inspectVideo(loud).seconds)
        range.moveStart(to: 0.5)
        range.moveEnd(to: 1.5)
        let saved = try await CaptureFiles(beside: loud, .trimmed).trim(loud, to: range)
        try expect(saved.info.audio && abs(saved.info.seconds - 1) < 0.1, "the sound is kept")
        print("PASS · H.264 and HEVC cut between key frames, exact first and last frames, no hidden footage, sound kept, unchanged originals")
    }

    static func render(_ folder: URL, _ output: URL?) async throws {
        let still = folder.appendingPathComponent("screenshot-2.png"), clip = folder.appendingPathComponent("recording-avc1.mp4")
        try ImageCodec.png(picture(1600, 900)).write(to: still)
        var seen: Set<Data> = []
        for theme in DesktopTheme.allCases {
            guard let markup = try await EditorView.open(still, theme: .storm) as? MarkupEditor,
                  let trim = try await EditorView.open(clip, theme: .storm) as? TrimEditor else { throw Failure(label: "editor") }
            markup.add(mark(.arrow, CGPoint(x: 300, y: 700), CGPoint(x: 560, y: 420)))
            markup.add(mark(.box, CGPoint(x: 580, y: 220), CGPoint(x: 1050, y: 420), ink: .amber))
            markup.add(mark(.oval, CGPoint(x: 1150, y: 500), CGPoint(x: 1450, y: 760), ink: .white))
            markup.add(mark(.redact, CGPoint(x: 120, y: 90), CGPoint(x: 520, y: 180)))
            trim.moveStart(to: 0.7)
            trim.moveEnd(to: 2.2)
            let marks = markup.markup.marks, range = trim.range
            markup.theme = theme
            trim.theme = theme
            try expect(markup.markup.marks == marks && trim.range == range && markup.dirty, "a palette change keeps the edit")
            for (name, view, size) in [("markup", markup as EditorView, CGSize(width: 1000, height: 660)),
                                       ("trim", trim, CGSize(width: 1000, height: 660)), ("narrow", markup, EditorView.minimum)] {
                view.setFrameSize(size)
                view.layoutSubtreeIfNeeded()
                let buttons = view.subviews.compactMap { $0 as? NSButton }.map(\.frame)
                for (index, box) in buttons.enumerated() {
                    try expect(view.bounds.contains(box) && !buttons.prefix(index).contains { $0.intersects(box) },
                               "\(name) controls overlap")
                }
                guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw Failure(label: "bitmap") }
                view.cacheDisplay(in: view.bounds, to: bitmap)
                guard let png = bitmap.representation(using: .png, properties: [:]) else { throw Failure(label: "png") }
                try expect(seen.insert(png).inserted, "\(name) looks the same in two palettes")
                if let output { try png.write(to: output.appendingPathComponent("\(name)-\(theme.rawValue).png")) }
            }
            trim.close()
        }
        print("PASS · both editors in \(DesktopTheme.allCases.count) palettes, live palette change and the narrowest window")
    }
}
