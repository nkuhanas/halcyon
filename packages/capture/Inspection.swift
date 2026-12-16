import AVFoundation
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A receipt about one owner-selected artifact. No paths, titles, metadata
/// dictionaries, directory enumeration, permissions or screen access.
package struct MediaInfo: Codable, Equatable, Sendable {
    package let format: String
    package let width, height: Int
    package let seconds: Double
    package let audio: Bool
    package let images: Int?
    package var pixels: Pixels { Pixels(width, height) }

    package static func inspect(_ url: URL) async throws -> MediaInfo {
        if url.pathExtension.lowercased() == "mp4" { return try await inspectVideo(url) }
        return try inspectImage(url)
    }

    private static func local(_ url: URL) throws {
        var s = stat()
        guard url.isFileURL, lstat(url.path, &s) == 0, s.st_mode & S_IFMT == S_IFREG,
              s.st_size > 0 else { throw CaptureIssue.missing }
    }

    package static func inspectImage(_ url: URL) throws -> MediaInfo {
        try local(url)
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let type = CGImageSourceGetType(source) as String?,
              type == UTType.png.identifier || type == UTType.gif.identifier,
              CGImageSourceGetStatus(source) == .statusComplete else { throw CaptureIssue.corrupt }
        let count = CGImageSourceGetCount(source)
        guard (1...1800).contains(count),
              let first = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = first[kCGImagePropertyPixelWidth] as? Int,
              let h = first[kCGImagePropertyPixelHeight] as? Int, Pixels(w, h).valid,
              CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) != nil
        else { throw CaptureIssue.corrupt }
        var seconds = 0.0
        if type == UTType.gif.identifier {
            guard CGImageSourceCreateImageAtIndex(source, count - 1, nil) != nil else { throw CaptureIssue.corrupt }
            for i in 0..<count {
                let delay: Double = autoreleasepool {
                    let meta = CGImageSourceCopyPropertiesAtIndex(source, i, nil) as? [CFString: Any]
                    let details = meta?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
                    return (details?[kCGImagePropertyGIFUnclampedDelayTime] as? Double)
                        ?? (details?[kCGImagePropertyGIFDelayTime] as? Double) ?? 0
                }
                seconds += delay
            }
        }
        return MediaInfo(format: type == UTType.png.identifier ? "png" : "gif", width: w, height: h,
                         seconds: seconds, audio: false, images: count)
    }

    static func movie(_ url: URL) throws -> AVURLAsset {
        try local(url)
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        guard let header = try handle.read(upToCount: 12), header.count == 12,
              header[4..<8] == Data("ftyp".utf8), header[8..<12] != Data("qt  ".utf8)
        else { throw CaptureIssue.unsupported }
        return AVURLAsset(url: url, options: [
            AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue
        ])
    }

    package static func inspectVideo(_ url: URL) async throws -> MediaInfo {
        let asset = try movie(url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        guard tracks.count == 1, let track = tracks.first else { throw CaptureIssue.corrupt }
        let (size, transform) = try await track.load(.naturalSize, .preferredTransform)
        let rect = CGRect(origin: .zero, size: size).applying(transform)
        let duration = try await asset.load(.duration).seconds
        let hasAudio = try await !asset.loadTracks(withMediaType: .audio).isEmpty
        guard (1...16_384).contains(rect.width), (1...16_384).contains(rect.height),
              Pixels(Int(rect.width), Int(rect.height)).valid,
              duration.isFinite, duration > 0, duration <= 86_400 else { throw CaptureIssue.corrupt }
        return MediaInfo(format: "mp4", width: Int(rect.width.rounded()), height: Int(rect.height.rounded()),
                         seconds: duration, audio: hasAudio, images: nil)
    }
}

extension ImageCodec {
    /// Offline frame extraction never falls back to a display or latest recording.
    package static func frame(_ url: URL, seconds: Double, maximum: Int = 0) async throws -> CGImage {
        let asset = try MediaInfo.movie(url)
        let duration = try await asset.load(.duration).seconds
        guard seconds.isFinite, seconds >= 0, seconds < duration else { throw CaptureIssue.geometry }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        if maximum > 0 { generator.maximumSize = CGSize(width: maximum, height: maximum) }
        generator.requestedTimeToleranceBefore = .zero
        // Audio may lead the first video sample. Receipt previews can use
        // the first available frame. An explicit timestamp stays exact.
        generator.requestedTimeToleranceAfter = maximum > 0 && seconds == 0 ? .positiveInfinity : .zero
        let result = try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 60_000))
        return result.image
    }
}
