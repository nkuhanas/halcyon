import AVFoundation
import Foundation

/// The part of a movie to keep, in seconds.
package struct TrimRange: Equatable, Sendable {
    package let duration: Double
    package private(set) var start: Double
    package private(set) var end: Double
    package var length: Double { end - start }
    package var whole: Bool { start == 0 && end == duration }
    private var shortest: Double { min(0.1, duration) }

    package init(duration: Double) {
        self.duration = duration
        start = 0
        end = duration
    }

    package mutating func moveStart(to seconds: Double) { start = min(max(0, seconds), end - shortest) }
    package mutating func moveEnd(to seconds: Double) { end = max(min(duration, seconds), start + shortest) }
}

extension CaptureFiles {
    /// Always encodes again. A copied stream has to start at the key frame before
    /// the cut and only hides the extra frames, so removed footage stays in the file.
    @concurrent
    package func trim(_ original: URL, to range: TrimRange) async throws -> SavedCapture {
        defer { cleanup() }
        guard spaceAvailable() else { throw CaptureIssue.storage }
        let before = try await MediaInfo.inspectVideo(original)
        let asset = try MediaInfo.movie(original)
        guard abs(before.seconds - range.duration) < 0.001,
              let track = try await asset.loadTracks(withMediaType: .video).first else { throw CaptureIssue.changed }
        let hevc = try await track.load(.formatDescriptions).first?.mediaSubType == .hevc
        guard let export = AVAssetExportSession(asset: asset, presetName: hevc ? AVAssetExportPresetHEVCHighestQuality
                                                                              : AVAssetExportPresetHighestQuality)
        else { throw CaptureIssue.encoder }
        // The presets copy a compatible stream. Composing each frame is what prevents that.
        var composition = try await AVVideoComposition.Configuration(for: asset)
        let shortest = try await track.load(.minFrameDuration)
        composition.frameDuration = shortest.isValid && shortest.seconds > 0 ? shortest : CMTime(value: 1, timescale: 30)
        export.videoComposition = AVVideoComposition(configuration: composition)
        export.timeRange = CMTimeRange(start: CMTime(seconds: range.start, preferredTimescale: 60_000),
                                       end: CMTime(seconds: range.end, preferredTimescale: 60_000))
        try await export.export(to: movie, as: .mp4)
        let after = try await MediaInfo.inspectVideo(movie)
        guard after.pixels == before.pixels, after.audio == before.audio,
              abs(after.seconds - range.length) < 0.15 else { throw CaptureIssue.corrupt }
        try Task.checkCancellation()
        return try await SavedCapture.existing(publish(movie))
    }
}
