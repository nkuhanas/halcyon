import AppKit
import CaptureMedia
import CaptureUI
import Foundation

extension Checks {
    @MainActor
    static func gates(_ directory: URL) async throws {
        let release = try CaptureLock.running(in: directory)
        defer { withExtendedLifetime(release) {} }
        func child(_ mode: String) throws {
            let peer = Process()
            peer.executableURL = Bundle.main.executableURL
            peer.arguments = [mode, directory.path]
            try peer.run()
            peer.waitUntilExit()
            try expect(peer.terminationStatus == 0, "peer exit")
        }
        guard case .idle = try CaptureGate.enter(nil, in: directory) else { throw Failure(label: "idle stop") }
        do {
            let panel = try CaptureLock.panel(in: directory)
            try withExtendedLifetime(panel) {
                try rejects("repeated access panel") { _ = try CaptureLock.panel(in: directory) }
            }
        }
        _ = try CaptureLock.panel(in: directory)
        try child("dead-peer")
        for early in [true, false] {
            var count = 0
            func attempt() async throws {
                guard case .acquired(let owner) = try CaptureGate.enter(.video, in: directory),
                      case .busy = try CaptureGate.enter(.still, in: directory) else { throw Failure(label: "gate") }
                if early { try child("stop-peer") }
                owner.watch { count += 1 }
                try await Task.sleep(for: .milliseconds(40))
                if !early {
                    try expect(count == 0, "stale stop across attempts")
                    try child("stop-peer")
                }
                guard case .stopSent = try CaptureGate.enter(.video, in: directory) else {
                    throw Failure(label: "second press")
                }
                for _ in 0..<100 where count == 0 { try await Task.sleep(for: .milliseconds(10)) }
                try await Task.sleep(for: .milliseconds(10))
                try expect(count == 1, "stop missing or repeated")
                owner.close()
            }
            try await attempt()
            try await Task.sleep(for: .milliseconds(50))
            guard case .idle = try CaptureGate.enter(nil, in: directory) else { throw Failure(label: "lock leaked") }
        }
        guard case .acquired(let photo) = try CaptureGate.enter(.full, in: directory),
              case .busy = try CaptureGate.enter(nil, in: directory) else { throw Failure(label: "stop crossed target") }
        photo.close()
        try withExtendedLifetime(photo) {
            guard case .acquired(let next) = try CaptureGate.enter(.video, in: directory) else {
                throw Failure(label: "save card retained lease")
            }
            next.close()
        }
        let unsafe = directory.appendingPathComponent("unsafe")
        try FileManager.default.createDirectory(at: unsafe, withIntermediateDirectories: false)
        try FileManager.default.createSymbolicLink(at: unsafe.appendingPathComponent("entry.lock"),
                                                   withDestinationURL: directory.appendingPathComponent("active.lock"))
        try rejects("linked lock") { _ = try CaptureGate.enter(.video, in: unsafe) }
        print("PASS · actual peer stop before/after registration, process death, idle, repeated, linked and stale stops")
    }

    @MainActor
    static func media(_ root: URL, _ evidence: URL?) async throws {
        let home = root.appendingPathComponent("A name (private)")
        let time = Date(timeIntervalSince1970: 1_800_001_000)
        let item = try CaptureFiles(home: home, kind: .still, at: time)
        let copy = try CaptureFiles(home: home, kind: .full, at: time)
        let saved = try await SavedCapture.save(Charts.image(), to: item)
        let other = try await SavedCapture.save(Charts.image(Pixels(100, 100)), to: copy)
        try expect(saved.file != other.file && other.file.lastPathComponent.hasSuffix("-2.png") &&
                   saved.info.pixels == Pixels(640, 360), "same-second collision")
        let data = try Data(contentsOf: saved.file)
        try expect(data == saved.png && saved.markdown.hasPrefix("![Screenshot](<file:") &&
                   saved.markdown.contains("%20"), "saved bytes, escaped link")
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        try expect(CaptureClipboard.image(data, to: board) && board.data(forType: .png) == data, "PNG pasteboard")
        let revision = board.changeCount
        try expect(!CaptureClipboard.image(Data(), to: board) && board.changeCount == revision, "invalid image")
        try expect(CaptureClipboard.text(saved.file.path, to: board) && board.string(forType: .string) == saved.file.path,
                   "hand off path")
        try expect(CaptureClipboard.text(saved.markdown, to: board) && board.string(forType: .string) == saved.markdown,
                   "hand off Markdown")
        if let evidence { try data.write(to: evidence.appendingPathComponent("chart.png")) }
        let file = try CaptureFiles(home: home, kind: .video, at: time)
        try rejects("foreign publication") { _ = try file.publish(saved.file) }
        try Data("broken".utf8).write(to: file.image)
        try rejects("invalid image") { _ = try MediaInfo.inspectImage(file.image) }
        file.cleanup()
        try expect(!FileManager.default.fileExists(atPath: file.staging.path), "abandoned stage")
        print("PASS · actual PNG, private pasteboard byte match, path, Markdown, collision, cleanup and bad output")

        let size = Pixels(320, 180)
        for kind in [CaptureKind.video, .gif] {
            let take = try CaptureFiles(home: home, kind: kind, at: time)
            defer { take.cleanup() }
            try await Charts.movie(take.movie, size: size, frames: 30, sparse: kind == .gif)
            let result = try await SavedCapture.finish(take, kind: kind, planned: size)
            try expect(result.info.pixels == size && !result.fallback && !result.info.audio &&
                       abs(result.info.seconds - 2) < 0.05, "duration, geometry and type")
            try expect(result.thumbnail != nil && result.png == nil, "decodable preview")
            let type = kind == .video ? "mp4" : "gif"
            try expect(result.info.format == type && result.file.pathExtension == type, "wrong container")
            if let evidence {
                try FileManager.default.copyItem(at: result.file, to: evidence.appendingPathComponent("clip." + type))
            }
            if kind == .gif {
                try expect(result.info.images == 4, "variable-frame-rate holds")
                let bytes = try Data(contentsOf: result.file)
                try expect(bytes.range(of: Data("NETSCAPE2.0".utf8)) != nil, "loop")
                for end in 0..<min(50, bytes.count) {
                    try rejects("truncated block") { _ = try GIFStream.imageBlock(Data(bytes.prefix(end)), size: size) }
                }
            } else {
                let early = try await ImageCodec.frame(result.file, seconds: 0.1)
                let late = try await ImageCodec.frame(result.file, seconds: 1.6)
                try expect(try ImageCodec.png(early) != ImageCodec.png(late), "frame selection")
                do {
                    _ = try await ImageCodec.frame(result.file, seconds: 2)
                    throw Failure(label: "past end")
                } catch CaptureIssue.geometry {}
                // A verified movie must survive failed GIF publication.
                let fallback = try CaptureFiles(home: home, kind: .gif, at: time)
                defer { fallback.cleanup() }
                try FileManager.default.copyItem(at: result.file, to: fallback.movie)
                try Data("busy".utf8).write(to: fallback.gif)
                let rescue = try await SavedCapture.finish(fallback, kind: .gif, planned: size)
                try expect(rescue.fallback && rescue.info.format == "mp4", "lost recording on GIF failure")
            }
        }
        print("PASS · real H.264 MP4, frame extraction, out-of-range refusal, sparse GIF timing and MP4 salvage")
    }

    static func bench(_ args: [String]) async throws {
        guard args.count == 3 else { throw Failure(label: "bench arguments") }
        let url = URL(fileURLWithPath: args[1])
        switch args[0] {
        case "png":
            guard let width = Int(args[2]), [1920, 3840].contains(width) else { throw Failure(label: "size") }
            try await benchmarkStill(in: url, width: width)
        case "make":
            guard let frames = Int(args[2]), (1...900).contains(frames) else { throw Failure(label: "size") }
            try await Charts.movie(url, size: Pixels(800, 450), frames: frames)
        case "gif":
            let info = try await MediaInfo.inspectVideo(url)
            try await AnimatedGIF.convert(url, to: URL(fileURLWithPath: args[2]), info: info)
        default: throw Failure(label: "task")
        }
    }
}
