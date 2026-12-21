import AppKit
import CaptureUI
import CaptureMedia
import ScreenCaptureKit

/// The only acquisition adapter. Control panels never enter through a
/// user-supplied path, display ID, bundle predicate or arbitrary rectangle.
@MainActor
struct Source {
    let filter: SCContentFilter
    let configuration: SCStreamConfiguration
    let expected: Pixels

    init(area: RequestedArea, cut: DesktopCut, kind: CaptureKind) async throws {
        guard CGPreflightScreenCaptureAccess() else { throw CaptureIssue.missing }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        try Task.checkCancellation()
        guard try DesktopCut() == cut, cut.screens.contains(area.screen),
              let display = content.displays.first(where: { $0.displayID == area.screen.id }),
              display.frame == cut.bounds(area.screen) else { throw CaptureIssue.changed }
        let config = SCStreamConfiguration()
        config.showsCursor = kind.records
        config.captureMicrophone = false
        config.capturesAudio = kind == .video && area.audio
        config.excludesCurrentProcessAudio = true
        config.queueDepth = 2
        config.minimumFrameInterval = CMTime(value: 1, timescale: Int32(kind.fps))
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.scalesToFit = true
        if let target = area.window {
            guard kind == .still, target.current,
                  let window = content.windows.first(where: { $0.windowID == target.id }),
                  window.isOnScreen, window.windowLayer == target.layer.rawValue,
                  window.owningApplication?.processID == target.pid,
                  !CaptureLayers.omit(window.owningApplication?.bundleIdentifier),
                  window.frame == target.frame else { throw CaptureIssue.changed }
            let single = SCContentFilter(desktopIndependentWindow: window)
            let scale = CGFloat(single.pointPixelScale)
            guard (1...4).contains(scale), (1...16_384).contains(window.frame.width),
                  (1...16_384).contains(window.frame.height) else { throw CaptureIssue.unsupported }
            let size = Pixels(Int((window.frame.width * scale).rounded()), Int((window.frame.height * scale).rounded()))
            guard size.valid else { throw CaptureIssue.geometry }
            config.ignoreShadowsSingleWindow = true
            config.ignoreGlobalClipSingleWindow = true
            filter = single
            expected = size
        } else {
            let all = Self.filter(display, content)
            config.sourceRect = area.plan.rect
            config.destinationRect = CGRect(x: 0, y: 0, width: area.plan.content.width, height: area.plan.content.height)
            expected = area.plan.output
            filter = all
        }
        config.width = expected.width
        config.height = expected.height
        configuration = config
    }

    // Omit selection UI, previous receipts and focus strips from documentation.
    private static func filter(_ display: SCDisplay, _ content: SCShareableContent) -> SCContentFilter {
        let exclude = content.applications.filter {
            $0.processID == getpid() || CaptureLayers.omit($0.bundleIdentifier)
        }
        let all = exclude.isEmpty
            ? SCContentFilter(display: display, excludingWindows: [])
            : SCContentFilter(display: display, excludingApplications: exclude, exceptingWindows: [])
        all.includeMenuBar = true
        return all
    }

    static func filter(_ id: UInt32) async throws -> SCContentFilter {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let display = content.displays.first(where: { $0.displayID == id }) else { throw CaptureIssue.changed }
        return filter(display, content)
    }

    func screenshot() async throws -> CGImage {
        try Task.checkCancellation()
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        try Task.checkCancellation()
        guard image.width == expected.width, image.height == expected.height else { throw CaptureIssue.geometry }
        return image
    }
}

/// One stream and one recording output per request. Keep accepting the
/// writer's terminal callback after a user stop from macOS's own menu.
@MainActor
final class Recorder: NSObject, SCStreamDelegate, SCRecordingOutputDelegate {
    private var state = RecordingState()
    private var stream: SCStream?
    private var output: SCRecordingOutput?
    private var expiry: Task<Void, Never>?
    private let onStarted: () -> Void
    private let onFinish: (Bool) -> Void
    private(set) var interrupted = false

    init(started: @escaping () -> Void, finished: @escaping (Bool) -> Void) {
        onStarted = started
        onFinish = finished
    }

    func begin(_ source: Source, to url: URL) throws {
        let config = SCRecordingOutputConfiguration()
        guard config.availableVideoCodecTypes.contains(.h264), config.availableOutputFileTypes.contains(.mp4)
        else { throw CaptureIssue.unsupported }
        config.outputURL = url
        config.outputFileType = .mp4
        config.videoCodecType = .h264
        let recorder = SCRecordingOutput(configuration: config, delegate: self)
        let video = SCStream(filter: source.filter, configuration: source.configuration, delegate: self)
        try video.addRecordingOutput(recorder)
        output = recorder
        stream = video
        timeout()
        video.startCapture { [weak self] error in
            let success = error == nil
            Task { @MainActor in self?.receive(success ? .streamStarted : .failed) }
        }
    }

    func stop() { receive(.stop) }

    private func timeout() {
        expiry?.cancel()
        expiry = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(12)) } catch { return }
            self?.receive(.failed)
        }
    }

    private func receive(_ event: RecordingState.Event) {
        switch state.receive(event) {
        case .none: break
        case .showTimer:
            expiry?.cancel()
            onStarted()
        case .stopStream:
            timeout()
            stream?.stopCapture { [weak self] error in
                if error != nil { Task { @MainActor in self?.streamInterrupted() } }
            }
        case .checkFile: finish(true)
        case .abort: finish(false)
        }
    }

    private func streamInterrupted() {
        guard !state.terminal else { return }
        interrupted = true
        timeout()
    }

    private func finish(_ completed: Bool) {
        expiry?.cancel()
        if !completed { stream?.stopCapture(completionHandler: nil) }
        stream = nil
        output = nil
        onFinish(completed)
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: any Error) {
        Task { @MainActor in self.streamInterrupted() }
    }

    nonisolated func recordingOutputDidStartRecording(_ recordingOutput: SCRecordingOutput) {
        Task { @MainActor in self.receive(.writerStarted) }
    }

    nonisolated func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
        Task { @MainActor in self.receive(.fileClosed) }
    }

    nonisolated func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: any Error) {
        Task { @MainActor in self.receive(.failed) }
    }
}
