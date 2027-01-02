import AppKit
import AVFoundation
import CaptureMedia
import CaptureUI
import HalcyonActivity
import HalcyonAppearance
import HalcyonEvents
import ScreenCaptureKit
import SuiteModel

private final class ClipOutput: NSObject, SCStreamOutput, SCStreamDelegate, Sendable {
    let buffer: ClipBuffer
    private let ended: @Sendable (_ byOwner: Bool) -> Void

    init(_ buffer: ClipBuffer, ended: @escaping @Sendable (Bool) -> Void) {
        self.buffer = buffer
        self.ended = ended
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        if type != .screen {
            guard sample.isValid else { return }
            nonisolated(unsafe) let sound = sample
            _ = buffer.assumeIsolated { $0.append(sound, from: type == .microphone ? .mic : .mac) }
            return
        }
        guard type == .screen, sample.isValid, sample.imageBuffer != nil,
              let info = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let raw = info.first?[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete else { return }
        // Frames arrive on the buffer's own queue, which is its executor.
        nonisolated(unsafe) let frame = sample
        _ = buffer.assumeIsolated { $0.append(frame) }
    }

    func stream(_ stream: SCStream, didStopWithError error: any Error) {
        ended((error as? SCStreamError)?.code == .userStopped)
    }
}

/// Runs only while clipping is on. It has no window. Footage lives in this
/// process, so turning clipping off, locking or sleeping discards it.
@MainActor
final class ClipController: NSObject, NSApplicationDelegate {
    private enum Wait { case locked, asleep, displays, inactive }

    private let gate: ClipGate
    private let store: ClipStore
    private let length: ClipSelection
    private let mic: ClipMicSelection
    private let micLevel: ClipMicLevelSelection
    private let status = EventSignal(.clipStatus)
    private let surfaceChanged = EventSignal(.captureSurface)
    private var surfaces: EventToken?
    private var state: ClipState
    private var stream: SCStream?
    private var output: ClipOutput?
    private var display: Surface?
    private var waits: Set<Wait> = []
    private var attempt = 0, failures = 0, ticks = 0
    private var saving, switching: Task<Void, Never>?
    private var ending = false
    // Keep the one-second tick on time. The Mac may still sleep.
    private let awake = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                              reason: "Clipping")

    init(folder: URL, gate: ClipGate, profile: String) {
        self.gate = gate
        store = ClipStore(folder)
        length = ClipSelection(profile: profile)
        mic = ClipMicSelection(profile: profile)
        micLevel = ClipMicLevelSelection(profile: profile)
        state = ClipState(limit: length.current.seconds)
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        gate.watch(save: { [weak self] in self?.save($0) }, stop: { [weak self] in self?.finish() })
        length.observe { [weak self] next in
            guard let self else { return }
            state.limit = next.seconds
            output?.buffer.keep(next.seconds)
            publish()
        }
        mic.observe { [weak self] _ in self?.updateMic() }
        micLevel.observe { [weak self] next in self?.output?.buffer.micLevel(next.percent) }
        surfaces = surfaceChanged.observe { [weak self] in self?.hideOverlays() }
        observe()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        RunLoop.main.add(timer, forMode: .common)
        Activity.record(.info, .clippingStarted)
        publish()
        start()
    }

    // Finder reuses this process. The owner asked for the chooser.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        let options = NSWorkspace.OpenConfiguration()
        options.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: options)
        return false
    }

    private func observe() {
        func on(_ center: NotificationCenter, _ name: Notification.Name, _ act: @escaping @MainActor @Sendable () -> Void) {
            center.addObserver(forName: name, object: nil, queue: .main) { _ in MainActor.assumeIsolated { act() } }
        }
        let workspace = NSWorkspace.shared.notificationCenter, session = DistributedNotificationCenter.default()
        for (center, begin, end, wait) in [
            (session as NotificationCenter, Notification.Name("com.apple.screenIsLocked"), Notification.Name("com.apple.screenIsUnlocked"), Wait.locked),
            (workspace, NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification, .asleep),
            (workspace, NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification, .displays),
            (workspace, NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification, .inactive)] {
            on(center, begin) { [weak self] in self?.pause(wait) }
            on(center, end) { [weak self] in self?.resume(wait) }
        }
        on(.default, NSApplication.didChangeScreenParametersNotification) { [weak self] in self?.displaysChanged() }
    }

    private func start() {
        guard waits.isEmpty, !ending else { return }
        attempt += 1
        let current = attempt
        Task {
            do {
                let screens = try DesktopCut().screens
                let surface = try screens.first { $0.id == display?.id } ?? Surface.under(NSEvent.mouseLocation, in: screens)
                let filter = try await Source.filter(surface.id)
                let scale = CGFloat(filter.pointPixelScale)
                let size = Pixels(Int(filter.contentRect.width * scale) & ~1, Int(filter.contentRect.height * scale) & ~1)
                guard size.valid else { throw CaptureIssue.geometry }
                let buffer = ClipBuffer(size: size, fps: CaptureKind.video.fps, limit: state.limit)
                let next = ClipOutput(buffer) { [weak self] byOwner in
                    Task { @MainActor in self?.ended(current, byOwner: byOwner) }
                }
                let video = SCStream(filter: filter, configuration: Self.configuration(size, mic: false), delegate: next)
                try video.addStreamOutput(next, type: .screen, sampleHandlerQueue: buffer.queue)
                try video.addStreamOutput(next, type: .audio, sampleHandlerQueue: buffer.queue)
                try await video.startCapture()
                guard current == attempt, waits.isEmpty, !ending else {
                    try? await video.stopCapture()
                    await buffer.close()
                    return
                }
                (stream, output, display) = (video, next, surface)
                buffer.micLevel(micLevel.current.percent)
                (state.width, state.height) = (size.width, size.height)
                publish()
                // Joins a running stream, so a missing microphone never costs the picture.
                updateMic()
            } catch { ended(current, byOwner: false) }
        }
    }

    private static func configuration(_ size: Pixels, mic: Bool) -> SCStreamConfiguration {
        let config = SCStreamConfiguration()
        config.width = size.width
        config.height = size.height
        config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        config.minimumFrameInterval = CMTime(value: 1, timescale: Int32(CaptureKind.video.fps))
        config.queueDepth = 5
        config.showsCursor = true
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true
        config.sampleRate = ClipBuffer.sampleRate
        config.channelCount = 2
        config.captureMicrophone = mic
        return config
    }

    /// Follows the owner's switch without dropping footage. Changes run in order, and the last choice wins.
    private func updateMic() {
        guard stream != nil else { return }
        let previous = switching, current = attempt
        switching = Task {
            await previous?.value
            let wanted = mic.current == .on
            // macOS asks the first time only.
            let allowed = wanted ? await AVCaptureDevice.requestAccess(for: .audio) : false
            guard current == attempt, let stream, let output else { return }
            let listen = allowed && mic.current == .on
            var next: ClipState.Mic = listen ? .on : wanted && !allowed ? .unavailable : .off
            if listen != (state.mic == .on) {
                do {
                    if listen { try stream.addStreamOutput(output, type: .microphone, sampleHandlerQueue: output.buffer.queue) }
                    else { try stream.removeStreamOutput(output, type: .microphone) }
                    try await stream.updateConfiguration(Self.configuration(output.buffer.size, mic: listen))
                } catch {
                    guard current == attempt else { return }
                    Activity.record(.warning, .failed, .audio)
                    // Muting must be certain. A new stream starts without the microphone.
                    guard listen else { drop(); start(); return }
                    try? stream.removeStreamOutput(output, type: .microphone)
                    next = .unavailable
                }
            }
            guard current == attempt else { return }
            state.mic = next
            publish()
        }
    }

    /// Drops the footage along with the stream.
    private func drop() {
        attempt += 1
        if let stream { Task { try? await stream.stopCapture() } }
        if let output { Task { await output.buffer.close() } }
        stream = nil
        output = nil
        (state.held, state.bytes) = (0, 0)
        state.mic = .off
    }

    private func ended(_ attempt: Int, byOwner: Bool) {
        guard attempt == self.attempt, !ending else { return }
        drop()
        // macOS has its own Stop control. It means off, never a restart.
        if byOwner { finish(); return }
        failures += 1
        Activity.record(.warning, .interrupted, .stream)
        guard failures < 4 else {
            Activity.record(.error, .failed, .stream)
            finish()
            return
        }
        let retry = self.attempt
        Task {
            try? await Task.sleep(for: .seconds(2))
            if retry == self.attempt { start() }
        }
    }

    private func pause(_ wait: Wait) {
        waits.insert(wait)
        guard !state.paused else { return }
        state.paused = true
        drop()
        publish()
    }

    private func resume(_ wait: Wait) {
        guard waits.remove(wait) != nil, waits.isEmpty else { return }
        state.paused = false
        failures = 0
        publish()
        start()
    }

    private func displaysChanged() {
        guard let display, output != nil, let screens = try? DesktopCut().screens,
              !screens.contains(where: { $0.id == display.id && $0.frame.size == display.frame.size && $0.scale == display.scale })
        else { return }
        Activity.record(.info, .topologyChanged)
        drop()
        start()
    }

    // An app excluded at the start may have been replaced since.
    private func hideOverlays() {
        guard let display, let stream else { return }
        Task { if let filter = try? await Source.filter(display.id) { try? await stream.updateContentFilter(filter) } }
    }

    private func tick() {
        guard let buffer = output?.buffer else { return }
        let current = attempt
        Task {
            await buffer.fill()
            if await !buffer.healthy { ended(current, byOwner: false) }
        }
        ticks += 1
        guard ticks % 10 == 0 else { return }
        failures = 0
        measure()
        try? store.write(state)
    }

    private func measure() {
        guard let held = output?.buffer.held else { return }
        (state.held, state.bytes) = (Int(held.seconds), held.bytes)
    }

    private func publish() {
        measure()
        do { try store.write(state) } catch { Activity.record(.warning, .failed, .storage) }
        status.publish()
    }

    private func save(_ request: UInt8) {
        let moment = CMClockGetTime(CMClockGetHostTimeClock()).seconds
        let buffer = output?.buffer, previous = saving
        saving = Task {
            await previous?.value
            var file: URL?
            do {
                guard let buffer else { throw CaptureIssue.missing }
                let data = try await buffer.movie(through: moment)
                let files = try await CaptureController.files(FileManager.default.homeDirectoryForCurrentUser, .video, Date(), clip: true)
                defer { files.cleanup() }
                try await files.write(clip: data)
                file = try await SavedCapture.finish(files, kind: .video, planned: buffer.size).file
            } catch {
                Activity.record(.error, .failed, error as? CaptureIssue == .storage ? .storage : .encoder)
            }
            state.saved = ClipState.Saved(request: request, file: file?.path)
            publish()
        }
    }

    private func finish() {
        guard !ending else { return }
        ending = true
        Task {
            // A save asked for just before turning off still completes.
            await saving?.value
            drop()
            store.clear()
            gate.close()
            status.publish()
            Activity.record(.info, .clippingStopped)
            ProcessInfo.processInfo.endActivity(awake)
            NSApp.terminate(nil)
        }
    }
}

extension CaptureController {
    /// The recorder owns the footage. This process asks it for a save and shows the result.
    func saveClip() {
        phase = .exporting
        island.present(.working("Saving clip…"))
        job = Task { [weak self] in
            guard let self else { return }
            let store = ClipStore(folder)
            do {
                guard let request = try ClipGate.save(ClipStore.lock, in: folder) else {
                    message(nil, "Clipping is off", "Turn it on from the bar or with its shortcut.")
                    return
                }
                for _ in 0..<200 {
                    if let saved = store.read()?.saved, saved.request == request {
                        guard let path = saved.file else { throw CaptureIssue.encoder }
                        succeed(try await SavedCapture.existing(URL(fileURLWithPath: path)), on: nil)
                        return
                    }
                    try await Task.sleep(for: .milliseconds(100))
                }
                throw CaptureIssue.timeout
            } catch { message(.encoder, "Clip not saved", "If clipping just started, try again in a few seconds.") }
        }
    }
}
