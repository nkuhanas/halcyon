import Foundation
import Operations
import ProcessLaunch
import Scopes
#if os(macOS)
import AppKit
#endif

// Ctrl+V with an image, in a tab on another machine. The Mac's `hal` sends the image over its own SSH connection when the
// key is pressed, then pastes the file's path, which Claude and Codex attach. The other machine can never ask for the clipboard.

private let imageLimit = 32 << 20
/// The tab in front is not an agent's. The key goes to it as typed.
private let notAgent: Int32 = 3

/// Names this terminal to the `hal` it opens on another machine, so an image goes to the tab shown here.
let link = String(UUID().uuidString.lowercased().prefix(8))

/// The link this terminal was opened with, on the other machine.
func givenLink() -> String? {
    if insideHalcyon { return tmux(["show-options", "-qv", "@link"]).flatMap { Paste.link($0) ? $0 : nil } }
    return ProcessInfo.processInfo.environment["HALCYON_LINK"].flatMap { Paste.link($0) ? $0 : nil }
}

/// Opens another machine's `hal` in this terminal.
@MainActor
func connect(_ host: String, _ arguments: [String], _ machine: ScopeMachine, fleet: Fleet? = nil) throws -> Int32 {
    let command = remote(host, arguments, machine, fleet: fleet)
    #if os(macOS)
    guard isatty(0) != 0, isatty(1) != 0 else { return try Terminal.run(command) }
    let send = ssh(host, "halcyon paste \(link)", machine), log = machine.settings.appending(path: "logs/paste.log")
    return try Terminal.relay(command) { done in
        DispatchQueue.main.async {
            guard let image = clipboardImage() else { return done(nil) }
            DispatchQueue.global().async { done(upload(image, send, log)) }
        }
    }
    #else
    return try Terminal.run(command)
    #endif
}

#if os(macOS)
/// The copied image as PNG. Nil when the clipboard also offers text, which pastes as before.
@MainActor
private func clipboardImage() -> Data? {
    let board = NSPasteboard.general
    guard let types = board.types, !types.contains(.string) else { return nil }
    if types.contains(.png) { return board.data(forType: .png) }
    guard types.contains(.tiff), let data = board.data(forType: .tiff) else { return nil }
    return NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:])
}

private func upload(_ image: Data, _ command: [String], _ log: URL) -> Data? {
    var reason = "the image is over \(imageLimit >> 20) MB"
    if image.count <= imageLimit {
        do {
            // Without this terminal: SSH must not ask on it while keys wait here.
            let result = try Platform.run(command, input: image, detached: true)
            if result.status == notAgent { return nil }
            if result.status == 0, let text = Paste.typed(result.out) { return text }
            reason = "status \(result.status) \(result.err.split(separator: "\n").last ?? "")"
        } catch { reason = "\(error)" }
    }
    // The key still reaches the agent, which says it has no image. This says why.
    let line = Data("\(Date().ISO8601Format()) image not pasted: \(reason)\n".utf8)
    if let file = try? FileHandle(forWritingTo: log) { file.seekToEndOfFile(); file.write(line); try? file.close() }
    else { try? line.write(to: log) }
    return nil
}
#endif

/// On the other machine: keeps the image from standard input for the agent's tab that `link` shows, and prints its path.
func receive(_ link: String, _ machine: ScopeMachine, home: String, key: String?) throws -> Int32 {
    guard Paste.link(link) else { throw Usage() }
    let shown = tmux(["list-clients", "-F", "#{@link} #{@halcyon}"]) ?? ""
    let session = shown.split(separator: "\n").map { $0.split(separator: " ") }.first { $0.count == 2 && $0[0] == link }?[1]
    let live = try call(machine, "sessions.list", [:], key: key)["sessions"] as? [[String: Any]] ?? []
    guard let session, let agent = live.first(where: { $0["id"] as? String == String(session) })?["agent"] as? String,
          ["claude", "codex"].contains(agent) else { return notAgent }
    var image = Data()
    while image.count <= imageLimit, let part = try FileHandle.standardInput.read(upToCount: 1 << 20), !part.isEmpty { image += part }
    guard image.count <= imageLimit else { throw ScopeError("the image is over \(imageLimit >> 20) MB") }
    print(try Paste.keep(image, in: URL(filePath: home).appending(path: ".cache/halcyon/pasted", directoryHint: .isDirectory), now: Date()).path)
    return 0
}
