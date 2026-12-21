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
        }
        for second in 21...27 {
            try await feed { await buffer.fill(now: CMTime(seconds: start + Double(second), preferredTimescale: 600)) }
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
        try expect(saved.file.lastPathComponent.hasPrefix("clip-") && saved.info.pixels == size && !saved.info.audio &&
                   abs(saved.info.seconds - held.seconds) < 1.1, "clip length")
        // Both ends decode, and the first frame comes from after the dropped footage.
        let first = try await level(ImageCodec.frame(saved.file, seconds: 0, maximum: 180))
        let final = try await level(ImageCodec.frame(saved.file, seconds: saved.info.seconds - 0.2))
        try expect(first > 198 && final >= first && final > 210, "the oldest footage came back")
        await buffer.close()
        print("PASS · rolling HEVC clip after dropped footage, still screen, exact end and private cleanup")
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
