import AVFoundation
import CaptureMedia
import CoreGraphics
import Foundation

enum Charts {
    static func image(_ size: Pixels = Pixels(640, 360)) throws -> CGImage {
        guard let canvas = CGContext(data: nil, width: size.width, height: size.height, bitsPerComponent: 8,
                                     bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw CaptureIssue.encoder }
        for i in 0..<32 {
            canvas.setFillColor(red: CGFloat(i) / 32, green: 0.43, blue: 0.6, alpha: 1)
            canvas.fill(CGRect(x: size.width * i / 32, y: 0, width: size.width / 32 + 1, height: size.height))
        }
        guard let output = canvas.makeImage() else { throw CaptureIssue.encoder }
        return output
    }

    /// H.264 source with movement, color transitions and optional stationary gaps.
    static func movie(_ url: URL, size: Pixels, frames: Int, sparse: Bool = false) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: size.width, AVVideoHeightKey: size.height
        ])
        let attributes = CVPixelBufferCreationAttributes(
            pixelFormatType: .init(rawValue: kCVPixelFormatType_32BGRA),
            size: .init(width: size.width, height: size.height))
        let receiver = writer.inputPixelBufferReceiver(for: input, pixelBufferAttributes: attributes)
        try writer.start()
        writer.startSession(atSourceTime: .zero)
        for i in 0..<frames where !sparse || i % 10 == 0 || i == frames - 1 {
            var pixel = try CVMutablePixelBuffer(attributes)
            pixel.accessUnsafeMutableRawPlaneBytes { planes in
                let row = planes[0].properties.bytesPerRow / 4
                let bytes = planes[0].bytes.bindMemory(to: UInt32.self)
                for y in 0..<size.height {
                    for x in 0..<size.width {
                        let bar = (x + i * 6) % size.width < 48
                        let value = (i < frames / 2 ? 0xff34668a : 0xffbc6c45) + UInt32((y / 20) % 4) * 0x030502
                        bytes[row * y + x] = bar ? 0xffe1f0f4 : value
                    }
                }
            }
            try await receiver.append(CVReadOnlyPixelBuffer(pixel),
                                      with: CMTime(value: Int64(i), timescale: 15))
        }
        writer.endSession(atSourceTime: CMTime(value: Int64(frames), timescale: 15))
        receiver.finish()
        await writer.finishWriting()
        guard writer.status == .completed else { throw CaptureIssue.encoder }
    }
}
