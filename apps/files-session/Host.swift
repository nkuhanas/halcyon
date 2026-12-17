import AppKit
import os
import Darwin
import DesktopProfile
import FileDefaults
import Foundation
import HalcyonAppearance

/// A Ghostty argument is an opaque one-use ticket, never a directory,
/// filename, URL or shell fragment. Retire the private request at both ends.
private struct Ticket: Codable {
    let marker: UUID
    let profile: String
    let issuer: ProcessLife
    let expires: UInt64
    let parent: String
    let identity: Node

    static func file(_ registry: Receivers, _ marker: UUID) -> URL {
        registry.directory.appendingPathComponent("open-" + marker.uuidString)
    }

    func publish(_ registry: Receivers) throws {
        try PrivateStore.write(JSONEncoder().encode(self), to: Self.file(registry, marker))
    }

    static func consume(_ registry: Receivers, marker: UUID) throws -> String {
        let url = file(registry, marker)
        guard let data = PrivateStore.read(url, limit: 8_192), unlink(url.path) == 0,
              let ticket = try? JSONDecoder().decode(Self.self, from: data),
              ticket.marker == marker, ticket.profile == registry.profile,
              ticket.expires > PrivateStore.now, ProcessLife(ticket.issuer.pid) == ticket.issuer,
              ticket.parent.hasPrefix("/"), !ticket.parent.utf8.contains(0),
              ticket.identity.kind == S_IFDIR, (try? Node(ticket.parent)) == ticket.identity
        else { throw FileIssue.stale }
        return ticket.parent
    }
}

package enum FilesHost {
    /// Replacement, not a wrapper that remains alive after exec. Registered
    /// receiver birth and terminal parent must both survive the transition.
    package static func run(_ value: String, profile: DesktopProfile, theme: DesktopTheme) throws -> Never {
        guard isatty(STDIN_FILENO) != 0, isatty(STDOUT_FILENO) != 0 else { throw FileIssue.terminal }
        let registry = try Receivers(profile: profile.id)
        let marker: UUID
        let directory: String
        if value == "home" {
            marker = UUID()
            directory = FileDefaults.home.path
        } else if let token = UUID(uuidString: value) {
            marker = token
            directory = try Ticket.consume(registry, marker: token)
        } else { throw FileIssue.invalidTarget }
        let overlay = YaziOverlay(home: FileDefaults.home, profile: profile.id)
        try overlay.install(theme)
        let entry = try registry.enroll(marker: marker)
        guard unsetenv("YAZI_ID") == 0, unsetenv("YAZI_PID") == 0,
              setenv("HALCYON_FILES_ID", entry.marker.uuidString, 1) == 0,
              setenv("YAZI_CONFIG_HOME", overlay.root.path, 1) == 0,
              setenv("XDG_RUNTIME_DIR", registry.temp.path, 1) == 0
        else { throw FileIssue.terminal }
        try execute(["--client-id", String(entry.id), directory])
    }

    /// Ordinary shell entry with the user's arguments. Never enroll such a
    /// session for navigation. Respect an explicit ID or a custom runtime.
    package static func interactive(_ arguments: [String], profile: DesktopProfile, theme: DesktopTheme) throws -> Never {
        let overlay = YaziOverlay(home: FileDefaults.home, profile: profile.id)
        guard getenv("YAZI_CONFIG_HOME") == nil, (try? overlay.install(theme)) != nil,
              setenv("YAZI_CONFIG_HOME", overlay.root.path, 1) == 0 else { try execute(arguments) }
        guard isatty(STDIN_FILENO) != 0, isatty(STDOUT_FILENO) != 0,
              getenv("YAZI_ID") == nil, getenv("XDG_RUNTIME_DIR") == nil,
              !arguments.contains(where: { $0.hasPrefix("--client-id") || $0 == "--version" || $0 == "-V" }),
              let registry = try? Receivers(profile: profile.id),
              let entry = try? registry.enroll(marker: UUID(), paletteOnly: true)
        else { try execute(arguments) }
        setenv("HALCYON_FILES_ID", entry.marker.uuidString, 1)
        try execute(["--client-id", String(entry.id)] + arguments)
    }

    package static func openHome() throws -> Never {
        try execute([FileDefaults.home.path])
    }

    private static func execute(_ args: [String]) throws -> Never {
        let binary = DesktopTerminal.yazi
        let arguments = [binary] + args
        var argv = arguments.map { strdup($0) }
        defer { for arg in argv { free(arg) } }
        guard !argv.contains(where: { $0 == nil }) else { throw FileIssue.storage }
        argv.append(nil)
        _ = argv.withUnsafeMutableBufferPointer { execv(binary, $0.baseAddress!) }
        throw FileIssue.terminal
    }

    package static func refresh(_ theme: DesktopTheme, profile: String) throws -> Int {
        let registry = try Receivers(profile: profile)
        let lock = try PrivateStore.lock(registry.directory, name: "request", wait: 2_500_000_000)
        defer { close(lock) }
        try YaziOverlay(home: FileDefaults.home, profile: profile).install(theme)
        let deadline = PrivateStore.now + 2_000_000_000
        let entries = try registry.current()
        if !entries.isEmpty { try YaziClient.checkTools() }
        var failed = false
        for entry in entries {
            do { try YaziClient(entry).reload(theme: theme.rawValue, until: deadline) }
            catch { failed = true }
        }
        guard !failed else { throw FileIssue.noEffect }
        return entries.count
    }
}

struct NewWindow {
    let registry: Receivers
    let profile: DesktopProfile
    let target: FileTarget
    let deadline: UInt64

    func launch(check: () throws -> Void, sent: () -> Void) throws -> YaziClient {
        guard let tool = DesktopTerminal.filesHost(home: FileDefaults.home),
              let base = DesktopTerminal.arguments(profile.ghosttyConfig, home: FileDefaults.home),
              Bundle(url: DesktopTerminal.ghostty)?.bundleIdentifier == "com.mitchellh.ghostty",
              let issuer = ProcessLife(getpid()) else { throw FileIssue.terminal }
        let ticket = Ticket(marker: UUID(), profile: profile.id, issuer: issuer, expires: deadline,
                            parent: target.parent, identity: target.directory)
        try ticket.publish(registry)
        defer { unlink(Ticket.file(registry, ticket.marker).path) }
        try target.check()
        try check()
        guard PrivateStore.now < deadline else { throw FileIssue.timeout }
        let token = ticket.marker
        let gate = DispatchSemaphore(value: 0)
        let result = LaunchReply()
        sent()
        DesktopEvidence.main {
            let config = NSWorkspace.OpenConfiguration()
            config.createsNewApplicationInstance = true
            config.promptsUserIfNeeded = false
            config.activates = true
            config.arguments = base + ["-e", tool.path, "host", token.uuidString]
            NSWorkspace.shared.openApplication(at: DesktopTerminal.ghostty, configuration: config) { app, error in
                if error == nil, let app { result.resolve(app.processIdentifier) }
                gate.signal()
            }
        }
        let start = PrivateStore.now
        guard start < deadline, gate.wait(timeout: .now() + .nanoseconds(Int(deadline - start))) == .success,
              let terminal = result.terminal, terminal.running(ProcessLife.ghosttyPath) else { throw FileIssue.terminal }
        var delay: UInt32 = 8_000
        while PrivateStore.now < deadline {
            if let entry = try registry.current().first(where: { $0.marker == token }) {
                guard entry.terminal == terminal else { throw FileIssue.terminal }
                return YaziClient(entry)
            }
            guard ProcessLife(terminal.pid) == terminal else { throw FileIssue.terminal }
            usleep(delay)
            delay = min(80_000, delay * 2)
        }
        throw FileIssue.timeout
    }
}

private final class LaunchReply: Sendable {
    private let value = OSAllocatedUnfairLock<ProcessLife?>(initialState: nil)
    var terminal: ProcessLife? { value.withLock { $0 } }
    func resolve(_ pid: pid_t) { value.withLock { $0 = ProcessLife(pid) } }
}
