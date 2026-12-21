import HalcyonActivity
import AppKit
import CaptureMedia
import DesktopProfile
import SuiteModel

@main
enum CaptureEntry {
    static let usage = """
    Halcyon Capture
    Open the installed app to choose a mode. Shortcuts use full, still, video, gif or stop.
    clipToggle keeps the last moments of one display in memory. clip saves them.
    For a specific local file, without screen access
        halcyon-capture inspect FILE
        halcyon-capture frame MOVIE.mp4 SECONDS > frame.png
    """

    @MainActor static func main() {
        umask(0o077)
        let args = Array(CommandLine.arguments.dropFirst())
        if args == ["--help"] { print(usage); return }
        if args == ["profile-check"] {
            guard let profile = ProfileSnapshot.installed else { exit(78) }
            print(profile.revision)
            return
        }
        if args.first == "inspect" || args.first == "frame" {
            Task.detached {
                do {
                    try await offline(args)
                    exit(0)
                } catch {
                    FileHandle.standardError.write(Data("Cannot read this local media or timestamp.\n".utf8))
                    exit(65)
                }
            }
            dispatchMain()
        }
        guard args.isEmpty || (args.count == 1 && (["stop", "clip", "clipToggle"].contains(args[0]) || CaptureKind(rawValue: args[0]) != nil)),
              Bundle.main.bundleIdentifier == "io.halcyon.capture", getuid() != 0 else {
            FileHandle.standardError.write(Data((usage + "\n").utf8))
            exit(64)
        }
        let folder = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Halcyon/Capture", isDirectory: true)
        do {
            let running = try CaptureLock.running(in: folder)
            let kind = args.first.flatMap(CaptureKind.init(rawValue:))
            var gate: CaptureGate?
            var recorder: ClipController?
            let clip = args == ["clip"]
            if args == ["clipToggle"] {
                guard let hold = try ClipGate.toggle(ClipStore.lock, in: folder) else { return }
                // Without access, fall through to the permission card.
                if CGPreflightScreenCaptureAccess(), let profile = ProfileSnapshot.installed?.profile {
                    recorder = ClipController(folder: folder, gate: hold, profile: profile.id)
                } else { hold.close() }
            } else if !args.isEmpty, !clip {
                switch try CaptureGate.enter(kind, in: folder) {
                case .acquired(let hold): gate = hold
                case .idle, .stopSent: return
                case .busy:
                    Activity.start(.capture)
                    Activity.record(.warning, .requestHeld, .busy)
                    NSSound.beep()
                    return
                }
            }
            Activity.start(.capture)
            let app = NSApplication.shared
            if app.activationPolicy() != .accessory { _ = app.setActivationPolicy(.accessory) }
            guard app.activationPolicy() == .accessory else {
                Activity.record(.error, .failed, .runtime)
                exit(70)
            }
            if let recorder {
                app.delegate = recorder
                withExtendedLifetime((running, recorder)) { app.run() }
                return
            }
            let controller = CaptureController(folder: folder, initial: kind, gate: gate, clip: clip)
            gate = nil
            app.delegate = controller
            withExtendedLifetime((running, controller)) { app.run() }
        } catch {
            Activity.start(.capture)
            Activity.record(.error, .failed, error as? CaptureIssue == .busy ? .busy : .storage)
            FileHandle.standardError.write(Data("Halcyon Capture is unavailable. Check tools/apps.sh status.\n".utf8))
            exit(75)
        }
    }

    private static func offline(_ args: [String]) async throws {
        guard args.count >= 2 else { throw CaptureIssue.unsupported }
        let file = URL(fileURLWithPath: args[1])
        if args[0] == "inspect", args.count == 2 {
            let info = try await MediaInfo.inspect(file)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            try FileHandle.standardOutput.write(contentsOf: encoder.encode(info) + Data([10]))
        } else if args[0] == "frame", args.count == 3, file.pathExtension.lowercased() == "mp4",
                  let seconds = Double(args[2]), isatty(STDOUT_FILENO) != 1 {
            _ = try await MediaInfo.inspectVideo(file)
            let image = try await ImageCodec.frame(file, seconds: seconds)
            try FileHandle.standardOutput.write(contentsOf: ImageCodec.png(image))
        } else { throw CaptureIssue.unsupported }
    }
}
