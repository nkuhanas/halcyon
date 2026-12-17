import AppKit
import ApplicationServices
import QuartzCore
@testable import HalcyonUI

// Stock AppKit can constrain a titled window back onto a display when
// ordering it in. Override only frame constraints on both test hosts.
private final class Control: NSWindow {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}
private final class Cooperating: WorkspaceWindow {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Explicit Mac-only probe. The only AX action target is a newly spawned
/// child with one off-display window. Never accept an owner window or PID.
@main @MainActor
private enum FloatProbe {
    enum Failure: Error { case usage, access, display, focus, peer, layout, raise, reply }
    static let bounds = CGRect(x: -25_000, y: -25_000, width: 107, height: 79)

    static func main() {
        do {
            let args = Array(CommandLine.arguments.dropFirst())
            let app = NSApplication.shared
            guard app.setActivationPolicy(.accessory) else { throw Failure.focus }
            app.finishLaunching()
            switch args {
            case ["--control"], ["--window"], ["--pinned"]:
                try runChild(mode: args[0])
            case ["--check-order"]:
                guard AXIsProcessTrusted() else { throw Failure.access }
                let before = try run(mode: "--control")
                let after = try run(mode: "--window")
                let pinned = try run(mode: "--pinned")
                guard after == 10, pinned == 10 else { throw Failure.raise }
                print("PASS · stock \(before)/10 · cooperative \(after)/10 · pinned \(pinned)/10 before any repair")
                print("PASS · opt-in layer transition 1 → 0 → 1 · foreground and frames unchanged")
            default: throw Failure.usage
            }
        } catch {
            FileHandle.standardError.write(Data("Float check stopped · \(error)\n".utf8))
            exit(1)
        }
    }

    static func assertDetached() throws {
        guard !NSScreen.screens.isEmpty,
              NSScreen.screens.allSatisfy({ !$0.frame.intersects(bounds.insetBy(dx: -120, dy: -120)) })
        else { throw Failure.display }
    }

    static func make(_ type: NSWindow.Type) throws -> NSWindow {
        try assertDetached()
        let window = type.init(contentRect: bounds, styleMask: [.titled, .closable, .resizable, .miniaturizable],
                               backing: .buffered, defer: false)
        window.setFrameOrigin(bounds.origin)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.animationBehavior = .none
        window.ignoresMouseEvents = true
        guard window.frame.origin == bounds.origin else { throw Failure.layout }
        return window
    }

    static func front(_ window: NSWindow, expected: WorkspaceLayer = .tiled) throws {
        try assertDetached()
        window.orderFrontRegardless()
        NSApp.updateWindows()
        CATransaction.flush()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.025))
        guard !NSApp.isActive, !window.isKeyWindow, window.frame.origin == bounds.origin,
              window.isVisible, window.level.rawValue == expected.rawValue else { throw Failure.focus }
    }

    static func runChild(mode: String) throws {
        let panel = try make(mode == "--control" ? Control.self : Cooperating.self)
        defer { panel.close() }
        if mode == "--pinned" { (panel as? Cooperating)?.participate(initial: .floating) }
        try front(panel, expected: mode == "--pinned" ? .floating : .tiled)
        FileHandle.standardOutput.write(Data([1]))
        var input = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
        let end = ProcessInfo.processInfo.systemUptime + 5
        while poll(&input, 1, 0) == 0 && ProcessInfo.processInfo.systemUptime < end {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.010))
        }
    }

    struct Record: Equatable {
        let id: UInt32
        let rect: CGRect
        let layer: Int
    }

    static func stack(_ peer: pid_t) throws -> [Record] {
        try assertDetached()
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], 0)
                as? [[String: Any]] else { throw Failure.display }
        let pair = list.compactMap { entry -> Record? in
            guard let pid = entry[kCGWindowOwnerPID as String] as? pid_t, pid == getpid() || pid == peer,
                  let id = entry[kCGWindowNumber as String] as? UInt32,
                  let layer = entry[kCGWindowLayer as String] as? Int, (0...1).contains(layer),
                  let raw = entry[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: raw),
                  rect.origin.x == bounds.origin.x else { return nil }
            return Record(id: id, rect: rect, layer: layer)
        }
        guard pair.count == 2 else { throw Failure.layout }
        return pair
    }

    static func run(mode: String) throws -> Int {
        guard let owner = NSWorkspace.shared.frontmostApplication, !NSApp.isActive else { throw Failure.focus }
        let base = try make(Control.self)
        defer { base.close() }
        let peer = Process(), input = Pipe(), output = Pipe()
        peer.executableURL = Bundle.main.executableURL
        peer.standardInput = input
        peer.standardOutput = output
        peer.arguments = [mode]
        try peer.run()
        defer {
            input.fileHandleForWriting.closeFile()
            peer.waitUntilExit()
        }
        var ack = pollfd(fd: output.fileHandleForReading.fileDescriptor, events: Int16(POLLIN), revents: 0)
        guard poll(&ack, 1, 3000) == 1, output.fileHandleForReading.readData(ofLength: 1) == Data([1]),
              peer.isRunning else { throw Failure.peer }
        let child = AXUIElementCreateApplication(peer.processIdentifier)
        var value: CFTypeRef?
        guard AXUIElementSetMessagingTimeout(child, 0.25) == .success,
              AXUIElementCopyAttributeValue(child, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement], windows.count == 1,
              AXUIElementSetMessagingTimeout(windows[0], 0.25) == .success else { throw Failure.peer }
        let element = windows[0]
        func change(_ desired: WorkspaceLayer) throws {
            guard peer.isRunning, let key = desired.actionKey(on: element, checking: {}),
                  AXUIElementPerformAction(element, key as CFString) == .success else { throw Failure.reply }
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.045))
        }
        let tile = UInt32(base.windowNumber)
        if mode == "--pinned" {
            // A higher level wins even when the tile reorders itself
            // during mouse tracking. No intervening AXRaise or focus.
            try front(base)
            let initial = try stack(peer.processIdentifier)
            guard initial[0].layer == 1, initial[1].id == tile else { throw Failure.layout }
            for _ in 0..<10 {
                try front(base)
                guard try stack(peer.processIdentifier) == initial, peer.isRunning, owner.isActive else {
                    throw Failure.layout
                }
            }
            try change(.tiled)
            try front(base)
            let lowered = try stack(peer.processIdentifier)
            guard lowered[0] == initial[1], lowered[1].id == initial[0].id, lowered[1].rect == initial[0].rect,
                  lowered[1].layer == 0, owner.isActive else { throw Failure.layout }
            try change(.floating)
            try front(base)
            guard try stack(peer.processIdentifier) == initial, owner.isActive else { throw Failure.layout }
            return 10
        }
        guard WorkspaceLayer.floating.actionKey(on: element, checking: {}) == nil else { throw Failure.reply }
        var confirmed = 0
        for _ in 0..<10 {
            try front(base)
            let before = try stack(peer.processIdentifier)
            guard before.first?.id == UInt32(base.windowNumber), peer.isRunning,
                  !owner.isTerminated, owner.isActive else { throw Failure.focus }
            guard AXUIElementPerformAction(windows[0], kAXRaiseAction as CFString) == .success else { throw Failure.reply }
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.045))
            let after = try stack(peer.processIdentifier)
            guard !NSApp.isActive, !base.isKeyWindow, !owner.isTerminated, owner.isActive else { throw Failure.focus }
            if after == before.reversed() { confirmed += 1 }
            else if after != before { throw Failure.layout }
        }
        return confirmed
    }
}
