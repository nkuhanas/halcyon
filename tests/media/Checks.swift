import AppKit
import AVFoundation
import CaptureMedia
import HalcyonAppearance
import ImageIO
import MediaEditor
import UniformTypeIdentifiers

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
            try crops()
            try await copies(folder)
            try await pictures(folder)
            try ranges()
            try await trims(folder)
            try await dragging(folder, args.isEmpty ? nil : URL(fileURLWithPath: args[1]))
            try await slicing(folder)
            try await volume(folder)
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

    static func crops() throws {
        let image = try picture(), before = try pixels(image)
        var markup = Markup(image)
        markup.add(mark(.redact, CGPoint(x: 100, y: 50), CGPoint(x: 140, y: 90)))
        markup.add(mark(.crop, CGPoint(x: 300.2, y: 200.9), CGPoint(x: 120.7, y: 60.4)))
        func check(_ frame: CGRect, _ message: String) throws {
            let result = try markup.flattened(), kept = try pixels(result)
            try expect(markup.frame == frame && result.width == Int(frame.width) && result.height == Int(frame.height), "\(message): size")
            for y in 0..<result.height {
                for x in 0..<result.width {
                    let (left, top) = (x + Int(frame.minX), y + Int(frame.minY))
                    let black = (100..<140).contains(left) && (50..<90).contains(top)
                    try expect(kept[y * result.width + x] == (black ? 0 : before[top * image.width + left]), "\(message): \(left),\(top)")
                }
            }
        }
        let first = CGRect(x: 120, y: 60, width: 181, height: 141)
        try check(first, "the kept part, with the mark drawn before it")
        markup.add(mark(.crop, CGPoint(x: 130, y: 70), CGPoint(x: 200, y: 100)))
        try check(CGRect(x: 130, y: 70, width: 70, height: 30), "a crop of a crop")
        markup.undo()
        try check(first, "undo")
        markup.undo()
        try check(CGRect(origin: .zero, size: markup.size), "the whole picture again")
        markup.redo()
        try expect(markup.dirty && markup.frame == first, "redo")
        markup.add(mark(.crop, CGPoint(x: 150, y: 80), CGPoint(x: 150.5, y: 80)))
        try expect(markup.frame == first, "a click crops nothing")
        print("PASS · crops in whole pixels, marks kept in place, a crop of a crop, undo and redo")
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

    static func write(_ images: [CGImage], _ type: UTType, _ file: URL, _ options: [CFString: Any] = [:]) throws {
        guard let output = CGImageDestinationCreateWithURL(file as CFURL, type.identifier as CFString, images.count, nil)
        else { throw Failure(label: "fixture \(type)") }
        for image in images { CGImageDestinationAddImage(output, image, options as CFDictionary) }
        try expect(CGImageDestinationFinalize(output), "fixture \(type)")
    }

    static func pictures(_ root: URL) async throws {
        let folder = root.appendingPathComponent("viewer")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let image = try picture(60, 40)
        for name in ["shot 10.png", "shot 2.png"] { try write([image], .png, folder.appendingPathComponent(name)) }
        try write([image], .jpeg, folder.appendingPathComponent("Photo.JPG"), [kCGImagePropertyOrientation: 6])
        for name in ["notes.txt", ".hidden.png", "source.ts", "shot 3.png"] { try Data("x".utf8).write(to: folder.appendingPathComponent(name)) }
        let list = await MediaFiles.folder(of: folder.appendingPathComponent("shot 2.png"))
        try expect(list.map(\.lastPathComponent) == ["Photo.JPG", "shot 2.png", "shot 3.png", "shot 10.png"], "name order, only media")
        func names(_ from: Int, _ forward: Bool) -> [String] {
            MediaFiles.beyond(list[from], in: list, forward: forward).map(\.lastPathComponent)
        }
        try expect(names(1, true) == ["shot 3.png", "shot 10.png"] && names(3, false) == ["shot 3.png", "shot 2.png", "Photo.JPG"]
                   && names(3, true).isEmpty && names(0, false).isEmpty, "nearest first and both ends")
        let gone = await MediaFiles.folder(of: folder.appendingPathComponent("shot 5.png"))
        try expect(gone.map(\.lastPathComponent).firstIndex(of: "shot 5.png") == 3, "a deleted file keeps its place")
        do { _ = try await EditorView.open(list[2], theme: .storm); throw Failure(label: "a damaged picture opened") } catch is CaptureIssue {}

        guard let plain = try await EditorView.open(list[1], theme: .storm) as? MarkupEditor,
              let turned = try await EditorView.open(list[0], theme: .storm) as? MarkupEditor else { throw Failure(label: "viewer") }
        try expect(try pixels(plain.markup.image) == pixels(image), "a picture loads pixel for pixel")
        try expect(turned.markup.size == CGSize(width: 40, height: 60), "a photo is turned upright")
        var steps: [Bool] = []
        plain.onStep = { steps.append($0) }
        for (code, flags) in [(UInt16(123), NSEvent.ModifierFlags([.function, .numericPad])), (124, [.function, .numericPad])] {
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                                               context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)
            else { throw Failure(label: "event") }
            plain.keyDown(with: event)
        }
        try expect(steps == [false, true], "arrow keys")

        let moving = folder.appendingPathComponent("moving.gif")
        guard let context = CGContext(data: nil, width: 60, height: 40, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw Failure(label: "context") }
        var frames: [CGImage] = []
        for level in [0.1, 0.5, 0.9] {
            context.setFillColor(red: level, green: level, blue: level, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 60, height: 40))
            frames.append(context.makeImage()!)
        }
        try write(frames, .gif, moving, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.05]])
        guard let animation = try await EditorView.open(moving, theme: .storm) as? MarkupEditor else { throw Failure(label: "GIF") }
        animation.begin()
        var seen: Set<UInt32> = []
        for _ in 0..<300 where seen.count < 3 {
            try await Task.sleep(for: .milliseconds(10))
            if let frame = animation.playing { seen.insert(try pixels(frame)[0]) }
        }
        try expect(seen.count == 3, "the GIF moves")
        animation.close()
        print("PASS · folder order, both ends, damaged and deleted files, exact pixels, upright photos, arrow keys and moving GIFs")
    }

    static func wait(_ done: @MainActor () -> Bool) async throws {
        for _ in 0..<1500 where !done() { try await Task.sleep(for: .milliseconds(10)) }
        try expect(done(), "timed out")
    }

    static func ranges() throws {
        func parts(_ slices: Slices) -> [[Double]] { slices.list.map { [$0.start, $0.end] } }
        var slices = Slices(duration: 10)
        try expect(slices.whole && slices.length == 10, "a fresh movie")
        for (at, expected) in [(1.0, [[1.0, 10]]), (2, [[1, 2]]), (5, [[1, 2], [5, 10]]), (6, [[1, 2], [5, 6]]), (8, [[1, 2], [5, 6], [8, 10]]),
                               (3, [[1, 2], [3, 5], [5, 6], [8, 10]]), (4, [[1, 2], [3, 4], [5, 6], [8, 10]])] {
            slices.snip(at: at)
            try expect(parts(slices) == expected, "S at \(at): \(parts(slices))")
        }
        try expect(slices.length == 5 && !slices.whole && slices.index(at: 2) == nil && slices.index(at: 5) == 2, "kept length")
        for at in [5, 5.05, 7.95, 4.95, 10, 99] {
            var same = slices
            same.snip(at: at)
            try expect(same == slices, "too short at \(at)")
        }
        slices.move(.end, of: 1, to: 99)
        slices.move(.start, of: 2, to: -3)
        try expect(parts(slices) == [[1, 2], [3, 5], [5, 6], [8, 10]] && slices.kept.count == 3, "edges stop at the neighbor, and touching slices are one")
        slices.move(.start, of: 3, to: 50)
        slices.move(.end, of: 0, to: 0)
        try expect(abs(slices.list[3].length - 0.1) < 1e-9 && abs(slices.list[0].length - 0.1) < 1e-9, "the shortest slice")
        slices.remove(1)
        try expect(slices.list.count == 3 && slices.list[1].start == 5, "remove")
        var all = Slices(duration: 10)
        all.snip(at: 0)
        try expect(all.whole && all.list.count == 1, "one slice of everything")
        var dragged = Slices(duration: 10)
        dragged.move(.end, of: 0, to: 4)
        try expect(parts(dragged) == [[0, 4]], "the end of an unmarked movie")
        var short = Slices(duration: 0.05)
        short.move(.start, of: 0, to: 1)
        try expect(short.whole, "a movie shorter than the shortest slice")
        print("PASS · slices start, end, run to the next one or the end, and never overlap")
    }

    /// Each frame's brightness is its index, so a kept frame can be identified.
    nonisolated static func movie(_ url: URL, codec: AVVideoCodecType, frames: Int, turned: Bool = false) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: turned ? .mov : .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: codec, AVVideoWidthKey: 320, AVVideoHeightKey: 180,
            AVVideoCompressionPropertiesKey: [AVVideoMaxKeyFrameIntervalKey: 300],
        ])
        if turned { input.transform = CGAffineTransform(rotationAngle: .pi / 2) }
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
                for index in 0..<144_000 { buffer.floatChannelData![channel][index] = sinf(Float(index) * 0.06) * 0.1 * Float(index / 48_000 + 1) }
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

    /// The peak in the middle of each half.
    nonisolated static func loudness(_ movie: URL) async throws -> [Float] {
        let asset = AVURLAsset(url: movie)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { throw Failure(label: "sound") }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false])
        reader.add(output)
        reader.startReading()
        var data = Data()
        while let sample = output.copyNextSampleBuffer() { if let block = sample.dataBuffer { data.append(try block.dataBytes()) } }
        let samples = data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        return [1, 3].map { quarter in samples[(samples.count * quarter / 4 - 4000)..<(samples.count * quarter / 4 + 4000)].map(abs).max() ?? 0 }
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
            // 0.5 and 0.6 seconds from both sides of a second that goes.
            for at in [0.5, 1, 2, 2.6, 2.8] { editor.snip(at: at) }
            editor.undo()
            editor.undo()
            editor.redo()
            try expect(editor.slices.list.map(\.end) == [1, 2.6], "undo and redo")
            editor.save()
            try await wait { !editor.saving }
            guard let saved else { throw Failure(label: "trim") }
            try expect(saved.file.lastPathComponent == "recording-\(codec.rawValue)-trimmed.mp4" && !editor.dirty, "name")
            try expect(saved.info.pixels == Pixels(320, 180) && abs(saved.info.seconds - 1.1) < 0.05, "geometry and length")
            try expect(try Data(contentsOf: original) == bytes, "the original changed")
            for (at, from) in [(0.0, 0.5), (0.4, 0.9), (0.5, 2), (1, 2.5)] {
                let kept = try await level(ImageCodec.frame(saved.file, seconds: at))
                let source = try await level(ImageCodec.frame(original, seconds: from))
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
            try expect((32...35).contains(samples), "\(samples) frames in 1.1 seconds")
        }
        let loud = folder.appendingPathComponent("recording-sound.mp4")
        try await addSound(to: folder.appendingPathComponent("recording-avc1.mp4"), as: loud)
        var range = try await Slices(duration: MediaInfo.inspectVideo(loud).seconds)
        for at in [0.2, 0.8, 2.2, 2.8] { range.snip(at: at) }
        let saved = try await CaptureFiles(beside: loud, .trimmed).trim(loud, to: range)
        try expect(saved.info.audio && abs(saved.info.seconds - 1.2) < 0.1, "the sound is kept")
        let heard = try await loudness(saved.file)
        try expect(abs(heard[0] - 0.1) < 0.03 && abs(heard[1] - 0.3) < 0.03, "each slice keeps its own sound: \(heard)")
        let phone = folder.appendingPathComponent("phone.mov")
        try await movie(phone, codec: .hevc, frames: 90, turned: true)
        guard let upright = try await EditorView.open(phone, theme: .storm) as? TrimEditor else { throw Failure(label: "MOV") }
        try expect(upright.footage.pixels == Pixels(180, 320), "a turned movie")
        let turned = try await CaptureFiles(beside: phone, .trimmed).trim(phone, to: { var cut = $0; cut.snip(at: 1); return cut }(upright.slices))
        try expect(turned.file.lastPathComponent == "phone-trimmed.mp4" && turned.info.pixels == Pixels(180, 320), "a turned MOV becomes an upright MP4")
        let tone = folder.appendingPathComponent("tone.wav")
        try {
            let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48_000)!
            buffer.frameLength = 48_000
            try AVAudioFile(forWriting: tone, settings: format.settings).write(from: buffer)
        }()
        guard let sound = try await EditorView.open(tone, theme: .storm) as? TrimEditor else { throw Failure(label: "sound") }
        sound.snip(at: 0.5)
        try expect(sound.footage.pixels == nil && sound.slices.whole && !sound.dirty, "sound plays and is not trimmed")
        for editor in [upright, sound] { editor.close() }
        print("PASS · H.264 and HEVC slices cut between key frames and joined, exact first and last frames, no hidden footage, sound kept, turned MOV, sound files, unchanged originals")
    }

    /// A crop by keyboard and mouse, in a window that is never shown.
    static func dragging(_ folder: URL, _ output: URL?) async throws {
        // Four quarters of different brightness, so a picture shown upside down or shifted is caught.
        guard let context = CGContext(data: nil, width: 400, height: 200, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw Failure(label: "context") }
        for (index, level) in [0.2, 0.4, 0.6, 0.8].enumerated() {
            context.setFillColor(gray: level, alpha: 1)
            context.fill(CGRect(x: index % 2 * 200, y: index < 2 ? 100 : 0, width: 200, height: 100))
        }
        let file = folder.appendingPathComponent("quarters.png")
        try write([context.makeImage()!], .png, file)
        guard let editor = try await EditorView.open(file, theme: .storm) as? MarkupEditor else { throw Failure(label: "editor") }
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1000, height: 660), styleMask: .borderless, backing: .buffered, defer: true)
        window.contentView = editor
        editor.layoutSubtreeIfNeeded()
        guard let canvas = editor.subviews.first(where: { !($0 is NSButton) }),
              let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                         characters: "c", charactersIgnoringModifiers: "c", isARepeat: false, keyCode: 8) else { throw Failure(label: "canvas") }
        editor.keyDown(with: key)
        // The picture shows at twice its size, in the middle.
        func mouse(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) throws -> NSEvent {
            let at = canvas.convert(CGPoint(x: canvas.bounds.midX + (x - 200) * 2, y: canvas.bounds.midY + (y - 100) * 2), to: nil)
            guard let event = NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                                                 context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { throw Failure(label: "event") }
            return event
        }
        func shown(_ name: String) throws -> NSBitmapImageRep {
            guard let bitmap = canvas.bitmapImageRepForCachingDisplay(in: canvas.bounds) else { throw Failure(label: "bitmap") }
            canvas.cacheDisplay(in: canvas.bounds, to: bitmap)
            if let output { try bitmap.representation(using: .png, properties: [:])?.write(to: output.appendingPathComponent("\(name).png")) }
            return bitmap
        }
        /// Brightness at a place given as a share of the canvas's middle.
        func level(_ bitmap: NSBitmapImageRep, _ x: CGFloat, _ y: CGFloat) -> CGFloat {
            let scale = CGFloat(bitmap.pixelsWide) / canvas.bounds.width
            return bitmap.colorAt(x: Int((canvas.bounds.midX + x) * scale), y: Int((canvas.bounds.midY + y) * scale))?
                .redComponent ?? -1
        }
        canvas.mouseDown(with: try mouse(.leftMouseDown, 150, 60))
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, 300, 120))
        let during = try shown("crop-drag")
        try expect(!editor.dirty && abs(level(during, 40, -40) - 0.4) < 0.03 && level(during, 300, -40) < 0.2, "the rest fades while dragging")
        canvas.mouseUp(with: try mouse(.leftMouseUp, 300, 120))
        try expect(editor.markup.frame == CGRect(x: 150, y: 60, width: 150, height: 60), "dragged \(editor.markup.frame)")
        // 150 by 60 at twice its size: the quarters meet a third across and two thirds down.
        let after = try shown("crop-done")
        for (x, y, expected) in [(-100.0, -40.0, 0.2), (0, -40, 0.4), (-100, 40, 0.6), (0, 40, 0.8)] {
            try expect(abs(level(after, x, y) - expected) < 0.03, "shown at \(x),\(y): \(level(after, x, y)), not \(expected)")
        }
        try expect(level(after, 0, -100) < 0.2, "nothing outside the kept part")
        // The next drag starts from what is shown now.
        canvas.mouseDown(with: try mouse(.leftMouseDown, 125, 70))
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, 175, 90))
        canvas.mouseUp(with: try mouse(.leftMouseUp, 175, 90))
        try expect(editor.markup.frame == CGRect(x: 150, y: 60, width: 50, height: 20), "dragged again \(editor.markup.frame)")
        print("PASS · crop key, drag, fade, the kept part right way up and a second crop")
    }

    /// Slices by keyboard and mouse, in a window that is never shown.
    static func slicing(_ folder: URL) async throws {
        guard let editor = try await EditorView.open(folder.appendingPathComponent("recording-avc1.mp4"), theme: .storm) as? TrimEditor
        else { throw Failure(label: "editor") }
        defer { editor.close() }
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1000, height: 660), styleMask: .borderless, backing: .buffered, defer: true)
        window.contentView = editor
        editor.layoutSubtreeIfNeeded()
        guard let stage = editor.subviews.first(where: { !($0 is NSButton) }), let strip = stage.subviews.first else { throw Failure(label: "strip") }
        stage.layoutSubtreeIfNeeded()
        func press(_ text: String, _ code: UInt16, at seconds: Double) throws {
            editor.seek(seconds)
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                               characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)
            else { throw Failure(label: "event") }
            editor.keyDown(with: event)
        }
        // The strip has a margin of 12 at each end.
        func drag(_ from: Double, _ to: [Double], nudge: CGFloat = 0) throws {
            for (index, seconds) in ([from] + to).enumerated() {
                let at = strip.convert(CGPoint(x: 12 + (strip.bounds.width - 24) * seconds / 3 + (index == 0 ? nudge : 0), y: 20), to: nil)
                guard let event = NSEvent.mouseEvent(with: index == 0 ? .leftMouseDown : .leftMouseDragged, location: at, modifierFlags: [], timestamp: 0,
                                                     windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
                else { throw Failure(label: "event") }
                if index == 0 { strip.mouseDown(with: event) } else { strip.mouseDragged(with: event) }
            }
        }
        func parts(_ expected: [[Double]], _ label: String) throws {
            let list = editor.slices.list
            try expect(list.count == expected.count && zip(list, expected).allSatisfy { abs($0.start - $1[0]) < 0.01 && abs($0.end - $1[1]) < 0.01 },
                       "\(label): \(list)")
        }
        for at in [0.5, 1, 1.5] { try press("s", 1, at: at) }
        try parts([[0.5, 1], [1.5, 3]], "S")
        try press("s", 1, at: 2)
        try drag(1, [1.1, 1.2, 1.3])
        try parts([[0.5, 1.3], [1.5, 2]], "drag an end")
        editor.undo()
        try parts([[0.5, 1], [1.5, 2]], "a drag is one step")
        try drag(1, [1.8])
        try parts([[0.5, 1.5], [1.5, 2]], "an end stops at the next slice")
        try drag(1.5, [1.7], nudge: 2)
        try parts([[0.5, 1.5], [1.7, 2]], "right of a seam moves the later slice")
        try drag(2.5, [2.6])
        try parts([[0.5, 1.5], [1.7, 2]], "elsewhere moves only the playhead")
        try press("\u{7f}", 51, at: 0.7)
        try parts([[1.7, 2]], "remove")
        try press("r", 15, at: 0)
        try expect(!editor.dirty && editor.slices.list.isEmpty, "keep everything")
        try drag(0, [0.4])
        try parts([[0.4, 3]], "the start of an unmarked movie")
        print("PASS · S, remove, keep everything, dragged ends, seams and one undo step for a drag")
    }

    /// Nothing plays, so the checks stay silent.
    static func volume(_ folder: URL) async throws {
        func open(_ name: String) async throws -> (TrimEditor, NSSlider) {
            guard let editor = try await EditorView.open(folder.appendingPathComponent(name), theme: .storm) as? TrimEditor,
                  let slider = editor.subviews.compactMap({ $0 as? NSSlider }).first else { throw Failure(label: "volume") }
            return (editor, slider)
        }
        let (editor, slider) = try await open("recording-sound.mp4"), (silent, still) = try await open("recording-avc1.mp4")
        defer { editor.close(); silent.close() }
        var chosen: [Double] = []
        for view in [editor, silent] { view.onVolume = { chosen.append($0) } }
        func press(_ code: UInt16, _ view: TrimEditor) throws {
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                               characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)
            else { throw Failure(label: "event") }
            view.keyDown(with: event)
        }
        try expect(editor.volume == 1 && slider.doubleValue == 1 && slider.isEnabled && !still.isEnabled, "only a movie with sound has a volume")
        editor.volume = 0.1
        try expect(chosen.isEmpty && abs(slider.doubleValue - 0.1) < 0.001, "the remembered volume is not a new choice")
        for _ in 0..<3 { try press(125, editor) }
        try expect(editor.volume == 0 && slider.doubleValue == 0 && chosen.count == 3, "down stops at silence")
        slider.doubleValue = 0.98
        slider.sendAction(slider.action, to: slider.target)
        try press(126, editor)
        try expect(editor.volume == 1 && chosen.last == 1 && !editor.dirty, "the slider, up to full, and nothing to save")
        // Straight to the cell. The slider's own event loop would end this program early, and successfully.
        slider.frame = CGRect(x: 0, y: 0, width: 92, height: 28)
        func at(_ share: CGFloat) -> CGPoint { CGPoint(x: 92 * share, y: 14) }
        guard let cell = slider.cell, cell.startTracking(at: at(0.25), in: slider), cell.continueTracking(last: at(0.25), current: at(0.75), in: slider)
        else { throw Failure(label: "tracking") }
        cell.stopTracking(last: at(0.25), current: at(0.75), in: slider, mouseIsUp: true)
        try expect(abs(slider.doubleValue - 0.75) < 0.1 && slider.refusesFirstResponder, "dragged to \(slider.doubleValue)")
        chosen = []
        try press(125, silent)
        try expect(silent.volume == 1 && chosen.isEmpty, "no volume without sound")
        print("PASS · volume by slider and arrow keys, its ends, and movies without sound")
    }

    static func render(_ folder: URL, _ output: URL?) async throws {
        let still = folder.appendingPathComponent("screenshot-2.png"), clip = folder.appendingPathComponent("recording-sound.mp4")
        try ImageCodec.png(picture(1600, 900)).write(to: still)
        var seen: Set<Data> = []
        for theme in DesktopTheme.allCases {
            guard let markup = try await EditorView.open(still, theme: .storm) as? MarkupEditor,
                  let trim = try await EditorView.open(clip, theme: .storm) as? TrimEditor else { throw Failure(label: "editor") }
            markup.add(mark(.arrow, CGPoint(x: 300, y: 700), CGPoint(x: 560, y: 420)))
            markup.add(mark(.box, CGPoint(x: 580, y: 220), CGPoint(x: 1050, y: 420), ink: .amber))
            markup.add(mark(.oval, CGPoint(x: 1150, y: 500), CGPoint(x: 1450, y: 760), ink: .white))
            markup.add(mark(.redact, CGPoint(x: 120, y: 90), CGPoint(x: 520, y: 180)))
            await trim.loading?.value
            for at in [0.3, 0.8, 1.2, 1.9, 2.5] { trim.snip(at: at) }
            let marks = markup.markup.marks, slices = trim.slices
            markup.place = "12 of 340"
            trim.place = "12 of 340"
            markup.theme = theme
            trim.theme = theme
            try expect(markup.markup.marks == marks && trim.slices == slices && markup.dirty, "a palette change keeps the edit")
            for (name, view, size) in [("markup", markup as EditorView, CGSize(width: 1000, height: 660)),
                                       ("trim", trim, CGSize(width: 1000, height: 660)), ("narrow", markup, EditorView.minimum), ("trim-narrow", trim, EditorView.minimum)] {
                view.setFrameSize(size)
                view.layoutSubtreeIfNeeded()
                let buttons = view.subviews.filter { $0 is NSControl }.map(\.frame)
                try expect(buttons.allSatisfy { $0.width >= 20 && $0.midY == buttons[0].midY }, "\(name) controls in one line")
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
