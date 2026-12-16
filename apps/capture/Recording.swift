import HalcyonActivity
import AppKit
import CaptureMedia
import CaptureUI

extension CaptureController {
    func record(_ source: Source, _ area: RequestedArea, _ kind: CaptureKind, _ files: CaptureFiles) throws {
        deadline?.cancel()
        phase = .starting
        let writer = Recorder(started: { [weak self] in
            self?.started(area, kind, files)
        }, finished: { [weak self] closed in
            self?.finishRecording(area, kind, files, closed)
        })
        recorder = writer
        try writer.begin(source, to: files.movie)
    }

    private func started(_ area: RequestedArea, _ kind: CaptureKind, _ files: CaptureFiles) {
        guard phase == .starting else { return }
        Activity.record(.info, .recordingStarted)
        phase = .recording
        let start = ProcessInfo.processInfo.systemUptime
        let detail = area.plan.output.description + "  ·  " +
                     (kind == .gif ? "15 fps  ·  60s limit" : area.audio ? "Mac audio on" : "Mac audio off")
        let tick = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.phase == .recording else { return }
                let elapsed = max(0, Int(ProcessInfo.processInfo.systemUptime - start))
                if elapsed >= kind.limit {
                    Activity.record(.info, .recordingStopped, .limit)
                    self.stopReason = "Time limit"
                    self.stop()
                } else if elapsed % 5 == 0 && !files.spaceAvailable() {
                    Activity.record(.warning, .interrupted, .storage)
                    self.stopReason = "Storage low"
                    self.stop()
                } else {
                    self.island.present(.recording(kind: kind, elapsed: elapsed, detail: detail, expanded: self.expanded))
                }
            }
        }
        elapsedTimer = tick
        RunLoop.main.add(tick, forMode: .common)
        tick.fire()
    }

    func stop() {
        switch phase {
        case .selecting, .preparing: quit()
        case .starting, .recording:
            phase = .stopping
            elapsedTimer?.invalidate()
            if !hidden { island.present(.working("Finishing recording…")) }
            recorder?.stop()
        default: break
        }
    }

    private func finishRecording(_ area: RequestedArea, _ kind: CaptureKind, _ files: CaptureFiles, _ closed: Bool) {
        if recorder?.interrupted == true {
            Activity.record(.warning, .interrupted, .stream)
            stopReason = "Interrupted"
        } else if stopReason == nil { Activity.record(.info, .recordingStopped) }
        recorder = nil
        elapsedTimer?.invalidate()
        phase = .exporting
        if !hidden { island.present(.working(kind == .gif ? "Building GIF…" : "Checking recording…")) }
        job = Task { [weak self] in
            guard let self else { return }
            do {
                guard closed else { throw CaptureIssue.encoder }
                let saved = try await SavedCapture.finish(files, kind: kind, planned: area.plan.output)
                if saved.info.audio != area.audio {
                    Activity.record(.warning, .unverifiedAudio, .audio)
                    self.stopReason = "Check audio"
                }
                files.cleanup()
                self.succeed(saved, on: area.screen)
            } catch {
                // Do not call an interrupted file a success or erase a long take.
                let recovered = try? files.publish(files.movie, unverified: true)
                files.cleanup()
                if recovered != nil {
                    Activity.record(.warning, .interruptedFile, .unverified)
                    self.message(.encoder, "Recording incomplete", "Kept an unverified MP4 in Movies/Recordings.")
                } else {
                    self.message(.encoder, "No playable recording", "Check remaining storage and try a longer recording.")
                }
            }
        }
    }
}
