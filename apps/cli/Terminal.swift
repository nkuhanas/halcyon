import Foundation
import Operations
import ProcessLaunch
#if os(macOS)
import DesktopProfile
import HalcyonAppearance
#endif

/// This terminal, while `hal` or one of its tabs shows in it. Everything runs on the main loop, so a theme change
/// reaches the window at once, also while another program has it.
@MainActor
enum Terminal {
    static func write(_ text: String) {
        var rest = Data(text.utf8)[...]
        while !rest.isEmpty {
            let count = rest.withUnsafeBytes { Foundation.write(1, $0.baseAddress, $0.count) }
            if count < 0 { guard errno == EINTR || errno == EAGAIN else { return }; continue }
            rest = rest.dropFirst(count)
        }
    }

    static var size: (width: Int, height: Int) {
        var size = winsize()
        guard ioctl(1, UInt(TIOCGWINSZ), &size) == 0, size.ws_col > 0 else { return (80, 24) }
        return (Int(size.ws_col), Int(size.ws_row))
    }

    /// Runs the main loop until something on it makes `done` true.
    static func wait(until done: () -> Bool) {
        while !done() { RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 1)) }
    }

    private static var stop: [DispatchSourceSignal] = []
    #if os(macOS)
    private static var theme: ThemeSelection?
    #endif

    /// Shows the desktop theme until `end`. Inside Halcyon's tmux, or the owner's, the terminal around it decides.
    static func begin() {
        guard stop.isEmpty, isatty(0) != 0, isatty(1) != 0 else { return }
        // These reach the whole foreground group. The program in front answers them; this one must stay to clean up.
        for name in [SIGINT, SIGQUIT] { signal(name, SIG_IGN) }
        stop = [SIGTERM, SIGHUP].map { name in
            signal(name, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: name, queue: .main)
            source.setEventHandler { MainActor.assumeIsolated { Screen.leave(); release(); end(); exit(128 + name) } }
            source.resume()
            return source
        }
        #if os(macOS)
        guard ProcessInfo.processInfo.environment["TMUX"] == nil else { return }
        let profile = ProfileSnapshot.installed?.profile
        let selection = ThemeSelection(profile: profile?.id, base: profile?.theme)
        write(selection.current.terminalPalette)
        selection.observe { write($0.terminalPalette) }
        theme = selection
        #endif
    }

    static func end() {
        #if os(macOS)
        guard theme != nil else { return }
        theme?.stop()
        theme = nil
        write(DesktopTheme.terminalReset)
        #endif
    }

    private static func release() {
        Relay.restore()
    }

    /// As `run`, with pasted images answered here first.
    static func relay(_ arguments: [String], patience: Relay.Patience = Relay.Patience(), _ side: Relay.Side) throws -> Int32 {
        begin()
        ended = nil
        try Relay.start(arguments, patience: patience, side: side) { status in
            DispatchQueue.main.async { MainActor.assumeIsolated { ended = status } }
        }
        wait { ended != nil }
        return ended ?? 127
    }

    /// Undoes what a program on another machine had turned on and could not turn off: mouse reports, pasting, key and
    /// cursor modes, scrolling and colours. What is on the screen stays. The first byte ends an escape sequence that was cut off.
    static let restored = "\u{18}" + ["?2026l", "?1000l", "?1002l", "?1003l", "?1006l", "?1004l", "?2004l", "?1l", ">4;0m", "<9u", "r", "0m", "0 q", "?25h"]
        .map { "\u{1b}[" + $0 }.joined() + "\u{1b}>\u{1b}(B"

    private static var ended: Int32?

    /// Gives a program this terminal and returns its exit status.
    static func run(_ arguments: [String]) throws -> Int32 {
        begin()
        let pid = try Platform.foreground(arguments)
        ended = nil
        DispatchQueue.global().async {
            let status = Platform.wait(pid)
            DispatchQueue.main.async { MainActor.assumeIsolated { ended = status } }
        }
        wait { ended != nil }
        return ended ?? 127
    }
}
