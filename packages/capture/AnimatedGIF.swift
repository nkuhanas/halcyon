import AVFoundation
import Foundation
import VideoToolbox

/// Input is the bounded, already scaled, silent recording. Decode sequentially
/// and hold the last picture through sparse presentation timestamps.
package enum AnimatedGIF {
    package static func convert(_ input: URL, to output: URL, info: MediaInfo) async throws {
        let rate = CaptureKind.gif.fps
        guard !info.audio, info.width <= 800, info.height <= 900,
              info.seconds > 0, info.seconds <= Double(CaptureKind.gif.limit + 2) else {
            throw CaptureIssue.unsupported
        }
        let count = max(1, Int((info.seconds * Double(rate)).rounded()))
        let asset = try MediaInfo.movie(input)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw CaptureIssue.corrupt }
        let reader = try AVAssetReader(asset: asset)
        let video = AVAssetReaderTrackOutput(track: track,
            outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        video.alwaysCopiesSampleData = false
        guard reader.canAdd(video) else { throw CaptureIssue.unsupported }
        let provider = reader.outputProvider(for: video)
        try reader.start()
        defer { if reader.status == .reading { reader.cancelReading() } }
        let gif = try GIFStream(url: output, size: info.pixels)
        var emitted = 0
        func hold(_ frame: CGImage, until next: Int) throws {
            let end = min(next, count)
            guard emitted < end else { return }
            try Task.checkCancellation()
            // GIF counts centiseconds. Round boundaries and store sparse holds once.
            let ticks = (end * 100 + rate / 2) / rate - (emitted * 100 + rate / 2) / rate
            try autoreleasepool { try gif.add(frame, ticks: ticks) }
            emitted = end
        }
        var previous: CGImage?
        while let sample = try await provider.next() {
            try Task.checkCancellation()
            let t = sample.presentationTimeStamp.seconds
            guard t.isFinite, abs(t) < 65 else { throw CaptureIssue.corrupt }
            if let previous { try hold(previous, until: Int((t * Double(rate)).rounded())) }
            previous = try sample.withUnsafeSampleBuffer { buffer in
                guard let pixels = buffer.imageBuffer else { throw CaptureIssue.corrupt }
                var frame: CGImage?
                guard VTCreateCGImageFromCVPixelBuffer(pixels, options: nil, imageOut: &frame) == noErr,
                      let frame, frame.width == info.width, frame.height == info.height else {
                    throw CaptureIssue.corrupt
                }
                return frame
            }
        }
        guard reader.status == .completed, let previous else { throw CaptureIssue.corrupt }
        try hold(previous, until: count)
        try gif.finish()
    }
}
