import AVFoundation
import CoreMedia
import Foundation
import Synchronization

/// The last moments of one display, as closed and independently decodable
/// segments. They stay in memory. Only a save writes a file.
package struct ClipRing: Sendable {
    private struct Segment { let data: Data; let start, end: Double }
    private var header = Data()
    private var segments: [Segment] = []
    package private(set) var bytes = 0
    package var limit: Double { didSet { trim() } }

    package init(limit: Double) { self.limit = limit }

    package var held: Double { end - (segments.first?.start ?? 0) }
    package var end: Double { segments.last?.end ?? 0 }

    package mutating func open(_ data: Data) { header = data }

    package mutating func add(_ data: Data, start: Double, seconds: Double) {
        segments.append(Segment(data: data, start: start, end: start + seconds))
        bytes += data.count
        trim()
    }

    // Drop a segment only when the rest still covers the whole length.
    private mutating func trim() {
        while segments.count > 1, end - segments[1].start >= limit { bytes -= segments.removeFirst().data.count }
    }

    package var movie: Data? {
        guard !header.isEmpty, !segments.isEmpty else { return nil }
        var data = header
        data.reserveCapacity(header.count + bytes)
        for segment in segments { data.append(segment.data) }
        return data
    }
}

private final class SegmentSink: NSObject, AVAssetWriterDelegate, Sendable {
    let ring: Mutex<ClipRing>
    init(limit: Double) { ring = Mutex(ClipRing(limit: limit)) }

    func assetWriter(_ writer: AVAssetWriter, didOutputSegmentData data: Data, segmentType: AVAssetSegmentType,
                     segmentReport: AVAssetSegmentReport?) {
        if segmentType == .initialization { ring.withLock { $0.open(data) }; return }
        guard let track = segmentReport?.trackReports.first else { return }
        ring.withLock { $0.add(data, start: track.earliestPresentationTimeStamp.seconds, seconds: track.duration.seconds) }
    }
}

/// Encodes on the queue that delivers the frames. The capture adapter owns
/// the stream. This has no screen access.
package actor ClipBuffer {
    package static let segment = 2.0
    package nonisolated let queue = DispatchSerialQueue(label: "io.halcyon.capture.clip", qos: .userInitiated)
    package nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }
    package nonisolated let size: Pixels

    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private nonisolated let sink: SegmentSink
    private var last: CMSampleBuffer?
    private var lastAt = CMTime.invalid

    package init(size: Pixels, fps: Int, limit: Int) {
        self.size = size
        sink = SegmentSink(limit: Double(limit))
        writer = AVAssetWriter(contentType: .mpeg4Movie)
        writer.outputFileTypeProfile = .mpeg4AppleHLS
        writer.preferredOutputSegmentInterval = CMTime(seconds: Self.segment, preferredTimescale: 600)
        writer.delegate = sink
        input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: size.width, AVVideoHeightKey: size.height,
            AVVideoCompressionPropertiesKey: [
                AVVideoQualityKey: 0.6, AVVideoExpectedSourceFrameRateKey: fps,
                AVVideoAllowFrameReorderingKey: false, AVVideoMaxKeyFrameIntervalDurationKey: Self.segment,
            ] as [String: Any],
        ])
        input.expectsMediaDataInRealTime = true
        writer.add(input)
    }

    package nonisolated var held: (seconds: Double, bytes: Int) { sink.ring.withLock { ($0.held, $0.bytes) } }
    package nonisolated func keep(_ seconds: Int) { sink.ring.withLock { $0.limit = Double(seconds) } }

    /// False once the encoder has failed. The caller starts a fresh buffer.
    package var healthy: Bool { writer.status == .unknown || writer.status == .writing }

    @discardableResult
    package func append(_ sample: CMSampleBuffer) -> Bool {
        let at = sample.presentationTimeStamp
        if writer.status == .unknown {
            writer.initialSegmentStartTime = at
            guard writer.startWriting() else { return false }
            writer.startSession(atSourceTime: at)
        }
        guard writer.status == .writing, !lastAt.isValid || at > lastAt,
              input.isReadyForMoreMediaData, input.append(sample) else { return false }
        last = sample
        lastAt = at
        return true
    }

    /// A still screen sends no frames. Repeat its last one so segments keep closing.
    @discardableResult
    package func fill(now: CMTime = CMClockGetTime(CMClockGetHostTimeClock())) -> Bool {
        guard let last, let image = last.imageBuffer, let format = last.formatDescription,
              (now - lastAt).seconds >= 1 else { return false }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: now, decodeTimeStamp: .invalid)
        var copy: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: image, formatDescription: format,
                                                 sampleTiming: &timing, sampleBufferOut: &copy)
        return copy.map { append($0) } ?? false
    }

    /// Everything held up to `moment`, which waits for its open segment to close.
    package nonisolated func movie(through moment: Double) async throws -> Data {
        for _ in 0..<80 where sink.ring.withLock({ $0.end }) < moment { try await Task.sleep(for: .milliseconds(50)) }
        guard let data = sink.ring.withLock({ $0.movie }) else { throw CaptureIssue.missing }
        return data
    }

    package func close() {
        if writer.status == .writing { writer.cancelWriting() }
        last = nil
    }
}

extension CaptureFiles {
    /// Rewrap the segments as one ordinary movie without encoding them again.
    @concurrent
    package func write(clip data: Data) async throws {
        try data.write(to: segments, options: .withoutOverwriting)
        let source = AVURLAsset(url: segments)
        guard let track = try await source.loadTracks(withMediaType: .video).first,
              let export = AVAssetExportSession(asset: source, presetName: AVAssetExportPresetPassthrough)
        else { throw CaptureIssue.corrupt }
        // The first segment keeps its place in the session. Start the movie there.
        export.timeRange = try await track.load(.timeRange)
        try await export.export(to: movie, as: .mp4)
    }
}
