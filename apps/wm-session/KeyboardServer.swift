import AppKit
import BarSession
import DesktopProfile
import KeyboardLink
import OwnerDesktop

/// Lives strictly inside an already commissioned resident writer. The
/// listener has no AX surface. Commands take the same OwnerInbox path
/// (including supersession and focus fences) as a released workspace click.
@MainActor final class KeyboardServer {
    private let path: String
    private let listener: DispatchSourceRead
    private let profile: ProfileSnapshot
    private let commands: [String: Command]
    private let allowed: Set<String>
    private let offer: (Command) -> Bool
    private var stream: RailStream<OwnerCommand>?
    private var fence: CommandFence?
    private var closed = false

    init(_ snapshot: ProfileSnapshot, offer: @escaping (Command) -> Bool) throws {
        self.profile = snapshot
        self.offer = offer
        let slots = Set(snapshot.profile.banks.joined())
        var commands: [String: Command] = [:]
        for route in snapshot.profile.routes {
            // The profile and this build must agree on every action.
            guard let command = Command.named(route, slots: slots) else { throw TrialError.incompatible }
            commands[route] = command
        }
        self.commands = commands
        allowed = Set(commands.keys)
        let (fd, name) = try KeyChannel.listen()
        path = name
        listener = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        listener.setCancelHandler { close(fd) }
        listener.setEventHandler { [weak self] in self?.accept(fd) }
        listener.resume()
    }

    private func accept(_ fd: Int32) {
        guard !closed, let peer = try? KeyChannel.accept(fd) else { return }
        guard stream == nil, profile.keyboardEnrolled else { close(peer); return }
        let seat = CommandSeat(profile: profile.revision)
        fence = CommandFence(seat)
        stream = RailStream(peer, lost: { [weak self] in
            self?.stream = nil
            self?.fence = nil
        }, handle: { [weak self] in self?.receive($0) == true })
        stream?.send(CommandResponse.welcome(seat))
    }

    private func receive(_ request: OwnerCommand) -> Bool {
        guard !closed, let stream else { return false }
        let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier
        switch fence?.check(request, allowed: allowed, now: KeyChannel.now, foreground: pid) {
        case .accept:
            guard let command = commands[request.route] else { return false }
            let accepted = offer(command)
            stream.send(accepted ? CommandResponse.admitted(request.sequence) : .refused(request.sequence))
        case .refuse: stream.send(CommandResponse.refused(request.sequence))
        case .close, nil: return false
        }
        return true
    }

    func stop() {
        guard !closed else { return }
        closed = true
        listener.cancel()
        stream?.stop()
        stream = nil
        fence = nil
        unlink(path)
    }
}
