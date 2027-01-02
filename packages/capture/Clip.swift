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
        guard let track = segmentReport?.trackReports.first(where: { $0.mediaType == .video }) else { return }
        ring.withLock { $0.add(data, start: track.earliestPresentationTimeStamp.seconds, seconds: track.duration.seconds) }
    }
}

package enum ClipSound: Sendable { case mac, mic }

/// The Mac and the microphone as one track with no holes. A segmented movie
/// allows a single sound track, and the writer holds back the picture while it
/// is behind, so a source that is off, late or gone counts as silence.
private struct SoundMix {
    private let format = AVAudioFormat(standardFormatWithSampleRate: Double(ClipBuffer.sampleRate), channels: 2)!
    // Sample positions on the host clock. `pending` starts at `base`.
    private var base: Int64 = 0
    private var pending: [[Float]] = [[], []]
    private var ends: [ClipSound: Int64] = [:]
    private var converters: [ClipSound: AVAudioConverter] = [:]

    private static func position(_ time: CMTime) -> Int64 {
        time.convertScale(Int32(ClipBuffer.sampleRate), method: .default).value
    }

    mutating func start(_ time: CMTime) { base = Self.position(time) }

    mutating func add(_ sample: CMSampleBuffer, from sound: ClipSound, gain: Float) -> Bool {
        guard let pcm = converted(sample, from: sound), let planes = pcm.floatChannelData else { return false }
        let count = Int(pcm.frameLength), rate = Int64(ClipBuffer.sampleRate)
        var at = Self.position(sample.presentationTimeStamp)
        // Timestamps wobble. Join samples that nearly touch.
        if let end = ends[sound], abs(at - end) < rate / 20 { at = end }
        ends[sound] = at + Int64(count)
        // Too late to mix, or so early that the picture must have stopped.
        let skip = Int(max(0, base - at)), offset = Int(max(0, at - base))
        guard skip < count, offset < 8 * rate else { return false }
        for (channel, plane) in [planes[0], planes[1]].enumerated() {
            let short = offset + count - skip - pending[channel].count
            if short > 0 { pending[channel].append(contentsOf: repeatElement(0, count: short)) }
            for i in skip..<count { pending[channel][offset + i - skip] += plane[i] * gain }
        }
        return true
    }

    /// Hands over everything before `time`, with silence where nothing arrived.
    mutating func drain(to time: CMTime, into input: AVAssetWriterInput) {
        while input.isReadyForMoreMediaData {
            let count = Int(min(Self.position(time) - base, Int64(ClipBuffer.sampleRate) / 2))
            guard count > 0, let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)),
                  let planes = pcm.floatChannelData else { return }
            pcm.frameLength = pcm.frameCapacity
            for channel in 0..<2 {
                let ready = pending[channel].prefix(count)
                for i in 0..<count { planes[channel][i] = i < ready.count ? min(1, max(-1, ready[i])) : 0 }
            }
            guard let sample = pcm.sample(at: CMTime(value: base, timescale: Int32(ClipBuffer.sampleRate))),
                  input.append(sample) else { return }
            for channel in 0..<2 { pending[channel].removeFirst(min(count, pending[channel].count)) }
            base += Int64(count)
        }
    }

    // Microphones differ in rate and channels, and can change while clipping is on.
    private mutating func converted(_ sample: CMSampleBuffer, from sound: ClipSound) -> AVAudioPCMBuffer? {
        guard let description = sample.formatDescription, sample.numSamples > 0 else { return nil }
        let source = AVAudioFormat(cmAudioFormatDescription: description)
        guard let raw = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: AVAudioFrameCount(sample.numSamples)) else { return nil }
        raw.frameLength = raw.frameCapacity
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: Int32(sample.numSamples),
                                                          into: raw.mutableAudioBufferList) == noErr else { return nil }
        if source == format { return raw }
        if converters[sound]?.inputFormat != source { converters[sound] = AVAudioConverter(from: source, to: format) }
        let room = Double(raw.frameLength) * format.sampleRate / source.sampleRate
        guard let converter = converters[sound],
              let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(room) + 64) else { return nil }
        nonisolated(unsafe) var unread: AVAudioPCMBuffer? = raw
        var failure: NSError?
        converter.convert(to: out, error: &failure) { _, status in
            defer { unread = nil }
            status.pointee = unread == nil ? .noDataNow : .haveData
            return unread
        }
        return failure == nil && out.frameLength > 0 ? out : nil
    }
}

extension AVAudioPCMBuffer {
    package func sample(at time: CMTime) -> CMSampleBuffer? {
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: Int32(format.sampleRate)),
                                        presentationTimeStamp: time, decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil,
                             formatDescription: format.formatDescription, sampleCount: Int(frameLength), sampleTimingEntryCount: 1,
                             sampleTimingArray: &timing, sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sample)
        guard let sample, CMSampleBufferSetDataBufferFromAudioBufferList(
            sample, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0,
            bufferList: audioBufferList) == noErr else { return nil }
        return sample
    }
}

/// Encodes on the queue that delivers the frames. The capture adapter owns
/// the stream. This has no screen access.
package actor ClipBuffer {
    package static let segment = 2.0
    package static let sampleRate = 48_000
    package nonisolated let queue = DispatchSerialQueue(label: "io.halcyon.capture.clip", qos: .userInitiated)
    package nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }
    package nonisolated let size: Pixels

    private let writer: AVAssetWriter
    private let input, sound: AVAssetWriterInput
    private var mix = SoundMix()
    private nonisolated let sink: SegmentSink
    private nonisolated let micPercent = Atomic(100)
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
        sound = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: Self.sampleRate, AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: 192_000,
        ])
        sound.expectsMediaDataInRealTime = true
        writer.add(sound)
    }

    package nonisolated var held: (seconds: Double, end: Double, bytes: Int) { sink.ring.withLock { ($0.held, $0.end, $0.bytes) } }
    package nonisolated func keep(_ seconds: Int) { sink.ring.withLock { $0.limit = Double(seconds) } }
    /// Applies to sound that arrives from now on. What is held is already mixed.
    package nonisolated func micLevel(_ percent: Int) { micPercent.store(percent, ordering: .relaxed) }

    /// False once the encoder has failed. The caller starts a fresh buffer.
    package var healthy: Bool { writer.status == .unknown || writer.status == .writing }

    @discardableResult
    package func append(_ sample: CMSampleBuffer) -> Bool {
        let at = sample.presentationTimeStamp
        if writer.status == .unknown {
            writer.initialSegmentStartTime = at
            guard writer.startWriting() else { return false }
            writer.startSession(atSourceTime: at)
            mix.start(at)
        }
        // Sound trails the picture a little. Leave late samples room to arrive.
        mix.drain(to: at - CMTime(value: 1, timescale: 4), into: sound)
        guard writer.status == .writing, !lastAt.isValid || at > lastAt,
              input.isReadyForMoreMediaData, input.append(sample) else { return false }
        last = sample
        lastAt = at
        return true
    }

    /// On the same clock as the frames. Sound from before the first frame is dropped.
    @discardableResult
    package func append(_ sample: CMSampleBuffer, from sound: ClipSound) -> Bool {
        let gain = sound == .mic ? Float(micPercent.load(ordering: .relaxed)) / 100 : 1
        return writer.status == .writing && mix.add(sample, from: sound, gain: gain)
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
        for _ in 0..<100 where sink.ring.withLock({ $0.end }) < moment { try await Task.sleep(for: .milliseconds(50)) }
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
