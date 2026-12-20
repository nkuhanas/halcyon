import BarSession
import Darwin
import Foundation

/// The worker holds the exclusive writer lock for the entire lifetime of
/// this socket. Only one installed login bar may submit workspace releases.
@MainActor final class RailServer {
    private let path: String
    private let listener: DispatchSourceRead
    private let select: (Int) -> Void
    private let launcher: (LauncherRequest) -> Void
    private let screens: [UInt32]
    private let banks: [[Int]]
    private let firstBank: UInt32
    private var stream: RailStream<RailRequest>?
    private var last: NativeRail?
    private var session = UUID()
    private var release: UInt64 = 0
    private var closed = false

    init(_ topology: DisplayCut, select: @escaping (Int) -> Void,
         launcher: @escaping (LauncherRequest) -> Void) throws {
        self.select = select
        self.launcher = launcher
        screens = topology.screens.map { UInt32($0.panel.number) }
        banks = topology.banks
        firstBank = screens[topology.destination(topology.banks[0][0]) - 1]
        path = try RailEndpoint.path()
        let fd = try RailEndpoint.openSocket()
        var bound = false
        do {
            var st = stat()
            if lstat(path, &st) == 0 {
                guard st.st_uid == getuid(), st.st_mode & S_IFMT == S_IFSOCK, unlink(path) == 0
                else { throw SessionError.storage }
            } else if errno != ENOENT { throw SessionError.storage }
            try RailEndpoint.address(path) { Darwin.bind(fd, $0, $1) }
            bound = true
            guard chmod(path, 0o600) == 0, Darwin.listen(fd, 2) == 0 else { throw SessionError.transport }
        } catch {
            close(fd)
            if bound { unlink(path) }
            throw error
        }
        listener = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        listener.setCancelHandler { close(fd) }
        listener.setEventHandler { [weak self] in self?.accept(fd) }
        listener.resume()
    }

    private func accept(_ listener: Int32) {
        guard !closed else { return }
        let fd = Darwin.accept(listener, nil, nil)
        guard fd >= 0 else { return }
        do {
            guard stream == nil else { throw SessionError.transport }
            try RailEndpoint.configure(fd)
            try RailEndpoint.authenticate(fd, expecting: .bar)
        } catch { close(fd); return }
        session = UUID()
        release = 0
        stream = RailStream(fd, lost: { [weak self] in self?.stream = nil }) { [weak self] request in
            guard let self, !closed, let last else { return false }
            switch request {
            case .selection(let click):
                if click.applies(to: last, after: release, now: Clock.now) {
                    release = click.sequence
                    select(click.slot)
                }
            case .launcher(let request):
                launcher(request)
            }
            return true
        }
        if let last { publish(last.page, now: Clock.now) }
    }

    private func publish(_ page: NativeRail.Page, now: UInt64) {
        let next = NativeRail(session: session, revision: (last?.revision ?? 0) + 1, sent: now, page: page)
        last = next
        stream?.send(next)
    }

    func update(_ state: RailState) {
        let visible = screens.compactMap { id in
            state.visible.first { screens.count == 1 || banks[0].contains($0) == (id == firstBank) }
        }
        let page = NativeRail.Page(displays: screens, firstBank: firstBank, visible: visible,
                                   selected: state.selected, occupied: state.occupied, banks: banks)
        guard page.valid, !closed, page != last?.page else { return }
        publish(page, now: Clock.now)
    }

    /// False when no bar is connected to show it.
    func launcher(_ snapshot: LauncherSnapshot) -> Bool {
        guard let stream, !closed else { return false }
        stream.send(["launcher": snapshot])
        return true
    }

    func titles(_ titles: LauncherTitles) {
        guard !closed else { return }
        stream?.send(["titles": titles])
    }

    func pulse(_ now: UInt64) {
        guard let last, !closed, stream != nil, now >= last.sent + Clock.second else { return }
        let heartbeat = NativeRail(session: session, revision: last.revision, sent: now, page: last.page)
        self.last = heartbeat
        stream?.send(heartbeat)
    }

    func stop() {
        guard !closed else { return }
        closed = true
        listener.cancel()
        stream?.stop()
        stream = nil
        unlink(path)
    }
}
