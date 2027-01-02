import AVFoundation
import CaptureMedia
import Foundation
import SuiteModel

extension Checks {
    /// Gray level follows the frame's time, so a decoded frame says when it was taken.
    static func gray(_ size: Pixels, level: UInt8, at time: CMTime) throws -> CMSampleBuffer {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, size.width, size.height, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
        guard let buffer, CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess,
              let base = CVPixelBufferGetBaseAddress(buffer) else { throw Failure(label: "pixels") }
        memset(base, Int32(level), CVPixelBufferGetBytesPerRow(buffer) * size.height)
        CVPixelBufferUnlockBaseAddress(buffer, [])
        var format: CMVideoFormatDescription?, sample: CMSampleBuffer?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: buffer, formatDescriptionOut: &format)
        guard let format else { throw Failure(label: "format") }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: time, decodeTimeStamp: .invalid)
        CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: buffer, formatDescription: format,
                                                 sampleTiming: &timing, sampleBufferOut: &sample)
        guard let sample else { throw Failure(label: "sample") }
        return sample
    }

    static func tone(at time: CMTime, seconds: Double, rate: Double, channels: UInt32) throws -> CMSampleBuffer {
        let frames = Int(seconds * rate)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels),
              let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
              let planes = pcm.floatChannelData else { throw Failure(label: "tone") }
        pcm.frameLength = pcm.frameCapacity
        for channel in 0..<Int(channels) {
            for i in 0..<frames { planes[channel][i] = 0.4 * sin(Float(i) * 2 * .pi * 500 / Float(rate)) }
        }
        guard let sample = pcm.sample(at: time) else { throw Failure(label: "tone sample") }
        return sample
    }

    /// The loudest sample in each tenth of a second, across the file's only sound track.
    static func loudness(_ url: URL) async throws -> [Double] {
        let asset = AVURLAsset(url: url), tracks = try await asset.loadTracks(withMediaType: .audio)
        guard tracks.count == 1 else { throw Failure(label: "sound tracks") }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: tracks[0], outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false, AVNumberOfChannelsKey: 1])
        reader.add(output)
        reader.startReading()
        var pcm: [Int16] = []
        while let sample = output.copyNextSampleBuffer() {
            try sample.dataBuffer?.withUnsafeMutableBytes { pcm += $0.bindMemory(to: Int16.self) }
        }
        guard reader.status == .completed else { throw Failure(label: "sound decode") }
        let tenth = ClipBuffer.sampleRate / 10
        return stride(from: 0, to: pcm.count, by: tenth).map { start in
            Double(pcm[start..<min(start + tenth, pcm.count)].map { abs(Int($0)) }.max() ?? 0) / 32768
        }
    }

    static func level(_ image: CGImage) throws -> Int {
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw Failure(label: "pixel") }
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return Int(pixel[1])
    }

    static func clipRing() throws {
        var ring = ClipRing(limit: 6)
        ring.add(Data([9]), start: 0, seconds: 2)
        try expect(ring.movie == nil, "a clip without its header")
        ring.open(Data([0]))
        for n in 1...9 { ring.add(Data([UInt8(n)]), start: Double(n * 2), seconds: 2) }
        try expect(ring.held == 6 && ring.bytes == 3 && ring.movie == Data([0, 7, 8, 9]), "oldest dropped first")
        ring.add(Data([10]), start: 20, seconds: 1)
        try expect(ring.held == 7 && ring.movie == Data([0, 7, 8, 9, 10]), "never shorter than the length")
        ring.limit = 2
        try expect(ring.held == 3 && ring.movie == Data([0, 9, 10]), "a shorter length applies at once")
        print("PASS · clip length, order and size stay bounded")
    }

    static func clipMovie(_ root: URL) async throws {
        let size = Pixels(320, 180), fps = 30, buffer = ClipBuffer(size: size, fps: 30, limit: 6)
        // An arbitrary host time. 20 seconds of motion, then a still screen.
        let start = 81_234.5
        // Faster than real time, so wait whenever the encoder is behind.
        func feed(_ offer: () async throws -> Bool) async throws {
            for _ in 0..<500 {
                if try await offer() { return }
                try await Task.sleep(for: .milliseconds(2))
            }
            throw Failure(label: "encoder stalled")
        }
        for i in 0..<(20 * fps) {
            let time = CMTime(seconds: start + Double(i) / Double(fps), preferredTimescale: 600)
            try await feed { try await buffer.append(gray(size, level: UInt8(20 + i / 3), at: time)) }
            try await feed { try await buffer.append(tone(at: time, seconds: 1 / Double(fps), rate: 48_000, channels: 2), from: .mac) }
        }
        for second in 21...27 {
            try await feed { await buffer.fill(now: CMTime(seconds: start + Double(second), preferredTimescale: 600)) }
            // The Mac's sound has stopped arriving. A microphone with its own rate joins for two seconds.
            guard (22...23).contains(second) else { continue }
            for tenth in 0..<10 {
                let time = CMTime(seconds: start + Double(second) + Double(tenth) / 10, preferredTimescale: 44_100)
                try await feed { try await buffer.append(tone(at: time, seconds: 0.1, rate: 44_100, channels: 1), from: .mic) }
                // Turned down to a quarter for the last half second.
                if second == 23, tenth == 4 { buffer.micLevel(25) }
            }
        }
        try expect(await buffer.healthy, "encoder")
        let data = try await buffer.movie(through: start + 25)
        let held = buffer.held
        try expect((6...8.1).contains(held.seconds) && held.bytes < data.count && data.count < held.bytes + 8192, "held")
        let files = try CaptureFiles(home: root, kind: .video, at: Date(timeIntervalSince1970: 1_800_001_000), clip: true)
        defer { files.cleanup() }
        try await files.write(clip: data)
        let saved = try await SavedCapture.finish(files, kind: .video, planned: size)
        files.cleanup()
        try expect(!FileManager.default.fileExists(atPath: files.staging.path), "raw segments left behind")
        try expect(saved.file.lastPathComponent.hasPrefix("clip-") && saved.info.pixels == size && saved.info.audio &&
                   abs(saved.info.seconds - held.seconds) < 1.1, "clip length")
        // Both ends decode, and the first frame comes from after the dropped footage.
        let first = try await level(ImageCodec.frame(saved.file, seconds: 0, maximum: 180))
        let final = try await level(ImageCodec.frame(saved.file, seconds: saved.info.seconds - 0.2))
        try expect(first > 198 && final >= first && final > 210, "the oldest footage came back")
        let sound = try await loudness(saved.file), opened = held.end - start - saved.info.seconds
        func heard(_ from: Double, _ to: Double) -> ArraySlice<Double> { sound[Int((from - opened) * 10)..<Int((to - opened) * 10)] }
        try expect(heard(opened, 19.8).allSatisfy { $0 > 0.3 } && heard(20.3, 21.8).allSatisfy { $0 < 0.01 } &&
                   heard(22.2, 23.3).allSatisfy { $0 > 0.2 } && heard(23.65, 23.85).allSatisfy { (0.05...0.15).contains($0) } &&
                   heard(24.3, 25).allSatisfy { $0 < 0.01 }, "sound out of place")
        await buffer.close()
        print("PASS · rolling HEVC clip after dropped footage, still screen, Mac sound, late microphone and its level, silent gaps, exact end and private cleanup")
    }

    @MainActor
    static func clipGate(_ directory: URL) async throws {
        let store = ClipStore(directory), name = ClipStore.lock
        func peer(_ mode: String) throws -> Int32 {
            let child = Process()
            child.executableURL = Bundle.main.executableURL
            child.arguments = [mode, directory.path]
            try child.run()
            child.waitUntilExit()
            return child.terminationStatus
        }
        try expect(try ClipGate.save(name, in: directory) == nil && store.read() == nil, "save while off")
        for early in [true, false] {
            guard let gate = try ClipGate.toggle(name, in: directory) else { throw Failure(label: "turn on") }
            var state = ClipState(limit: 30)
            state.held = 12
            try store.write(state)
            try expect(store.read() == state, "state")
            var saves: [UInt8] = [], stops = 0
            if early { try expect(try peer("save-peer") == 0, "save peer") }
            gate.watch(save: { saves.append($0) }, stop: { stops += 1; gate.close() })
            try await Task.sleep(for: .milliseconds(40))
            if !early { try expect(saves.isEmpty && (try peer("save-peer")) == 0, "save crossed sessions") }
            for _ in 0..<100 where saves.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
            try expect(saves == [1] && stops == 0 && store.read() == state, "one save, still on")
            // A stop right behind a save loses neither.
            try expect(try ClipGate.save(name, in: directory) == 2 && peer("toggle-peer") == 0, "second press")
            for _ in 0..<100 where stops == 0 { try await Task.sleep(for: .milliseconds(10)) }
            try await Task.sleep(for: .milliseconds(20))
            try expect(stops == 1 && store.read() == nil, "stop repeated or still on")
        }
        // The file alone never makes clipping look active.
        try store.write(ClipState(limit: 30))
        try expect(store.read() == nil, "a crash left clipping on")
        store.clear()
        print("PASS · clip on, save, off, both orders, separate processes and a leftover state file")
    }
}
