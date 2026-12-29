import Foundation
import Operations
import ProcessLaunch
import Scopes
#if os(macOS)
import AppKit
#endif

// Ctrl+V with an image, in a tab on another machine. The Mac's `hal` sends the image among the keys of the SSH connection
// it already has, when the key is pressed. `halcyon relay` there keeps it as a file and pastes the file's path, which Claude
// and Codex attach. The other machine can never ask for the clipboard.

/// The link this terminal was opened with, which names it among the terminals that show tabs here.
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
    // Connecting again to a machine without a key-only alias can want Touch ID, so it gets longer to come back.
    let status = try Terminal.relay(command, patience: Relay.Patience(end: machine.hosts[host] == nil ? 120 : 30), .mac { key, done in
        DispatchQueue.main.async {
            guard let image = CopiedImage.png(.general) else {
                note("the clipboard has no single image, or has text", machine)
                return done(nil)
            }
            guard image.count <= Paste.limit else {
                note("the image is over \(Paste.limit >> 20) MB", machine)
                return done(nil)
            }
            DispatchQueue.global().async { done(Paste.frame(key: key, image: image)) }
        }
    })
    if [Relay.lost, Relay.silent, 255].contains(status) { Terminal.write(Terminal.restored) }
    if status == Relay.lost { record("lost \(host): SSH ended", in: "connections.log", machine) }
    if status == Relay.silent { record("lost \(host): SSH still ran, but nothing answered", in: "connections.log", machine) }
    return status == Relay.silent ? Relay.lost : status
    #else
    return try Terminal.run(command)
    #endif
}

/// On the other machine: runs a `halcyon` command in this terminal, and answers the images that come among its keys.
@MainActor
func relay(_ arguments: [String], _ machine: ScopeMachine, home: String) throws -> Int32 {
    guard isatty(0) != 0, isatty(1) != 0 else { throw Usage() }
    let link = String(UUID().uuidString.lowercased().prefix(8))
    setenv("HALCYON_LINK", link, 1)
    return try Terminal.relay([Bundle.main.executableURL?.resolvingSymlinksInPath().path ?? "halcyon"] + arguments, .other { image, done in
        DispatchQueue.global().async {
            do { done(try receive(image, link, machine, home: home)) }
            catch { note("\(error)", machine); done(nil) }
        }
    })
}

/// Keeps the image for the agent's tab that `link` shows, and returns its path to type. Nil for any other tab, which gets the key.
private func receive(_ image: Data, _ link: String, _ machine: ScopeMachine, home: String) throws -> Data? {
    let shown = tmux(["list-clients", "-F", "#{@link} #{@halcyon}"]) ?? ""
    let session = shown.split(separator: "\n").map { $0.split(separator: " ") }.first { $0.count == 2 && $0[0] == link }?[1]
    let live = try call(machine, "sessions.list", [:], key: nil)["sessions"] as? [[String: Any]] ?? []
    guard let session, let agent = live.first(where: { $0["id"] as? String == String(session) })?["agent"] as? String,
          ["claude", "codex"].contains(agent) else { return nil }
    let file = try Paste.keep(image, in: URL(filePath: home).appending(path: ".cache/halcyon/pasted", directoryHint: .isDirectory), now: Date())
    guard let typed = Paste.typed(file.path) else { throw ScopeError("cannot type the path \(file.path)") }
    return typed
}

/// The key still reaches the agent, which says it has no image. This says why.
private func note(_ reason: String, _ machine: ScopeMachine) { record("image not pasted: \(reason)", in: "paste.log", machine) }

private func record(_ text: String, in name: String, _ machine: ScopeMachine) {
    let log = machine.settings.appending(path: "logs/\(name)")
    let line = Data("\(Date().ISO8601Format()) \(text)\n".utf8)
    if let file = try? FileHandle(forWritingTo: log) { file.seekToEndOfFile(); file.write(line); try? file.close() }
    else {
        try? FileManager.default.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? line.write(to: log)
    }
}
