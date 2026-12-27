import AVFoundation
import Foundation

/// A part of a movie to keep, in seconds.
package struct Slice: Equatable, Sendable {
    package fileprivate(set) var start: Double
    package fileprivate(set) var end: Double
    package var length: Double { end - start }
}

/// The parts of a movie to keep, in order and never overlapping. None means the whole movie.
package struct Slices: Equatable, Sendable {
    package enum Edge: Sendable { case start, end }
    package let duration: Double
    package private(set) var list: [Slice] = []
    private var shortest: Double { min(0.1, duration) }

    package init(duration: Double) { self.duration = duration }

    /// What a saved copy holds. Slices that touch are one.
    package var kept: [Slice] {
        guard !list.isEmpty else { return [Slice(start: 0, end: duration)] }
        return list.reduce(into: []) { kept, slice in
            if let last = kept.last, last.end == slice.start { kept[kept.count - 1].end = slice.end } else { kept.append(slice) }
        }
    }
    package var length: Double { kept.reduce(0) { $0 + $1.length } }
    package var whole: Bool { kept == [Slice(start: 0, end: duration)] }
    package func index(at seconds: Double) -> Int? { list.firstIndex { $0.start <= seconds && seconds < $0.end } }

    /// Inside a slice this ends it. Elsewhere it starts one, which runs to the next slice or the end of the movie.
    package mutating func snip(at seconds: Double) {
        let at = min(max(0, seconds), duration)
        if let index = index(at: at) {
            if at - list[index].start >= shortest { list[index].end = at }
            return
        }
        let next = list.firstIndex { $0.start > at } ?? list.count
        let end = next < list.count ? list[next].start : duration
        if end - at >= shortest { list.insert(Slice(start: at, end: end), at: next) }
    }

    /// An edge stops at the neighboring slice.
    package mutating func move(_ edge: Edge, of index: Int, to seconds: Double) {
        if list.isEmpty { list = kept }
        guard list.indices.contains(index) else { return }
        switch edge {
        case .start: list[index].start = min(max(index > 0 ? list[index - 1].end : 0, seconds), list[index].end - shortest)
        case .end: list[index].end = max(min(index + 1 < list.count ? list[index + 1].start : duration, seconds), list[index].start + shortest)
        }
    }

    package mutating func remove(_ index: Int) { list.remove(at: index) }
}

/// Any sound or movie file macOS plays, not only this suite's own recordings.
package struct Footage: Equatable, Sendable {
    package let seconds: Double
    /// Nil for sound alone.
    package let pixels: Pixels?
    package let audio: Bool

    package static func asset(_ file: URL) -> AVURLAsset {
        AVURLAsset(url: file, options: [
            AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue,
            AVURLAssetPreferPreciseDurationAndTimingKey: true,
        ])
    }

    package static func read(_ file: URL) async throws -> Footage {
        let asset = asset(file)
        let (playable, duration) = try await asset.load(.isPlayable, .duration)
        let audio = try await !asset.loadTracks(withMediaType: .audio).isEmpty
        var pixels: Pixels?
        if let track = try await asset.loadTracks(withMediaType: .video).first {
            let (size, transform) = try await track.load(.naturalSize, .preferredTransform)
            let shown = CGRect(origin: .zero, size: size).applying(transform)
            pixels = Pixels(Int(shown.width.rounded()), Int(shown.height.rounded()))
        }
        guard playable, duration.seconds.isFinite, duration.seconds > 0, audio || pixels != nil, pixels?.valid != false
        else { throw CaptureIssue.unsupported }
        return Footage(seconds: duration.seconds, pixels: pixels, audio: audio)
    }
}

extension CaptureFiles {
    /// Always encodes again. A copied stream has to start at the key frame before
    /// the cut and only hides the extra frames, so removed footage stays in the file.
    @concurrent
    package func trim(_ original: URL, to slices: Slices) async throws -> SavedCapture {
        let kept = slices.kept
        let pieces = kept.count == 1 ? [movie] : kept.indices.map { staging.appendingPathComponent("slice-\($0).mp4") }
        defer {
            for piece in pieces { _ = unlink(piece.path) }
            cleanup()
        }
        let before = try await Footage.read(original)
        let asset = Footage.asset(original)
        guard abs(before.seconds - slices.duration) < 0.001,
              let track = try await asset.loadTracks(withMediaType: .video).first else { throw CaptureIssue.changed }
        let hevc = try await track.load(.formatDescriptions).first?.mediaSubType == .hevc
        // The presets copy a compatible stream. Composing each frame is what prevents that.
        var composition = try await AVVideoComposition.Configuration(for: asset)
        let shortest = try await track.load(.minFrameDuration)
        composition.frameDuration = shortest.isValid && shortest.seconds > 0 ? shortest : CMTime(value: 1, timescale: 30)
        for (slice, piece) in zip(kept, pieces) {
            guard spaceAvailable() else { throw CaptureIssue.storage }
            guard let export = AVAssetExportSession(asset: asset, presetName: hevc ? AVAssetExportPresetHEVCHighestQuality
                                                                                  : AVAssetExportPresetHighestQuality)
            else { throw CaptureIssue.encoder }
            export.videoComposition = AVVideoComposition(configuration: composition)
            export.timeRange = CMTimeRange(start: CMTime(seconds: slice.start, preferredTimescale: 60_000),
                                           end: CMTime(seconds: slice.end, preferredTimescale: 60_000))
            try await export.export(to: piece, as: .mp4)
        }
        if pieces.count > 1 { try await join(pieces) }
        let after = try await MediaInfo.inspectVideo(movie)
        // Sound ends on a whole packet, so every slice can run over a little.
        guard after.pixels == before.pixels, after.audio == before.audio,
              abs(after.seconds - slices.length) < 0.15 + 0.05 * Double(kept.count - 1) else { throw CaptureIssue.corrupt }
        try Task.checkCancellation()
        return try await SavedCapture.existing(publish(movie))
    }

    /// Copies finished pieces into one movie. Encoding several ranges in one export
    /// is simpler and stalls inside AVFoundation now and then (macOS 26).
    private func join(_ pieces: [URL]) async throws {
        guard spaceAvailable() else { throw CaptureIssue.storage }
        let assets = pieces.map(Footage.asset)
        defer { withExtendedLifetime(assets) {} }
        let joined = AVMutableComposition()
        var length = CMTime.zero
        for asset in assets {
            let duration = try await asset.load(.duration)
            try await joined.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: asset, at: length)
            length = length + duration
        }
        guard let export = AVAssetExportSession(asset: joined, presetName: AVAssetExportPresetPassthrough) else { throw CaptureIssue.encoder }
        try await export.export(to: movie, as: .mp4)
    }
}
