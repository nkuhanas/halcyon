import AppKit
import ApplicationServices

private final class Tiny: NSWindow {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Explicit Mac-only probe of the private focus calls the WM ships. It takes the keyboard for about
/// two seconds. Every target is a window of a child it just started. Never accept an owner window.
@main @MainActor
private enum TileFocusProbe {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--child", let count = Int(CommandLine.arguments[2]) {
            child(count)
        }
        guard AXIsProcessTrusted() else {
            print("Not run · this terminal has no Accessibility permission. Use an ordinary Ghostty window, not one inside hal.")
            exit(2)
        }
        exit(check() ? 0 : 1)
    }

    // Too small and faint for the WM to manage or the owner to notice.
    static func child(_ count: Int) -> Never {
        let windows = (0..<count).map { index -> NSWindow in
            let window = Tiny(contentRect: NSRect(x: 4, y: 90, width: 90, height: 24), styleMask: [.titled],
                              backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.animationBehavior = .none
            window.alphaValue = 0.02
            window.title = "\(index)"
            window.orderFrontRegardless()
            return window
        }
        func say(_ text: String) { FileHandle.standardOutput.write(Data((text + "\n").utf8)) }
        let source = DispatchSource.makeReadSource(fileDescriptor: STDIN_FILENO, queue: .main)
        source.setEventHandler {
            MainActor.assumeIsolated {
                switch String(decoding: FileHandle.standardInput.availableData, as: UTF8.self).first {
                case "s": say(NSApp.isActive ? windows.firstIndex(where: \.isKeyWindow).map(String.init) ?? "none" : "inactive")
                case "n": say(windows.map { "\($0.windowNumber)" }.joined(separator: " "))
                case "0": windows[0].orderFrontRegardless(); say("ok")
                case "1": windows[1].orderFrontRegardless(); say("ok")
                default: exit(0)
                }
            }
        }
        source.resume()
        NSApp.run()
        exit(0)
    }

    @MainActor final class Child {
        let process = Process(), input = Pipe(), output = Pipe()
        private(set) var numbers: [UInt32] = []
        private(set) var elements: [AXUIElement] = []
        var pid: pid_t { process.processIdentifier }

        init?(_ count: Int) {
            process.executableURL = Bundle.main.executableURL
            process.arguments = ["--child", "\(count)"]
            process.standardInput = input
            process.standardOutput = output
            guard (try? process.run()) != nil else { return nil }
            pump(0.6)
            numbers = ask("n").split(separator: " ").compactMap { UInt32($0) }
            var value: CFTypeRef?
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.25)
            guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
                  let found = value as? [AXUIElement], found.count == count, numbers.count == count else { return nil }
            func title(_ element: AXUIElement) -> String {
                var value: CFTypeRef?
                AXUIElementCopyAttributeValue(element, kAXTitleAttribute as CFString, &value)
                return value as? String ?? ""
            }
            elements = found.sorted { title($0) < title($1) }
        }
        func ask(_ command: String) -> String {
            input.fileHandleForWriting.write(Data(command.utf8))
            var ready = pollfd(fd: output.fileHandleForReading.fileDescriptor, events: Int16(POLLIN), revents: 0)
            guard poll(&ready, 1, 1000) == 1 else { return "" }
            return String(decoding: output.fileHandleForReading.availableData, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        func quit() { input.fileHandleForWriting.write(Data("q".utf8)); process.waitUntilExit() }
    }

    static func pump(_ seconds: Double) { RunLoop.current.run(until: Date(timeIntervalSinceNow: seconds)) }
    static func stack(_ numbers: [UInt32]) -> [UInt32] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], 0) as? [[String: Any]] ?? []
        return list.compactMap { $0[kCGWindowNumber as String] as? UInt32 }.filter(numbers.contains)
    }
    /// Milliseconds until the condition holds, or nil after 200 ms.
    static func until(_ condition: () -> Bool) -> Int? {
        let start = DispatchTime.now().uptimeNanoseconds
        while DispatchTime.now().uptimeNanoseconds - start < 200_000_000 {
            if condition() { return Int((DispatchTime.now().uptimeNanoseconds - start) / 1_000_000) }
            usleep(2_000)
        }
        return nil
    }

    static func check() -> Bool {
        guard QuietFocus.available, let tile = Child(1), let float = Child(1), let pair = Child(2),
              let owner = NSWorkspace.shared.frontmostApplication else { print("FAIL · could not start"); return false }
        defer { [tile, float, pair].forEach { $0.quit() } }
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], 0) as? [[String: Any]] ?? []
        let front = list.first {
            $0[kCGWindowOwnerPID as String] as? pid_t == owner.processIdentifier && $0[kCGWindowLayer as String] as? Int == 0
        }?[kCGWindowNumber as String] as? UInt32
        print("Hands off for three seconds.")
        while CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!) < 1 {
            usleep(100_000)
        }
        var passed = true
        func expect(_ name: String, _ app: Child, _ window: Int, order: [UInt32]) {
            let key = until { app.ask("s") == "\(window)" }
            pump(0.04)
            let held = stack(order) == order && app.ask("s") == "\(window)"
            passed = passed && key != nil && held
            print("\(key != nil && held ? "ok  " : "FAIL") · \(name) · keyboard \(key.map { "after \($0) ms" } ?? "is \(app.ask("s"))")"
                  + " · float \(stack(order) == order ? "above" : "covered")")
        }
        func lift(_ app: Child, _ window: Int, above order: [UInt32]) -> Int? {
            until { AXUIElementPerformAction(app.elements[window], kAXRaiseAction as CFString); usleep(4_000); return stack(order) == order }
        }

        let apart = [float.numbers[0], tile.numbers[0]]
        _ = float.ask("0")
        _ = QuietFocus.take(tile.pid, window: apart[1])
        expect("tile takes the keyboard", tile, 0, order: apart)
        for _ in 0..<4 {
            _ = tile.ask("0")
            _ = until { stack(apart) != apart }
            _ = QuietFocus.activate(float.pid, window: apart[0])
            let lifted = lift(float, 0, above: apart)
            _ = QuietFocus.take(tile.pid, window: apart[1])
            expect("covered float put back in \(lifted.map(String.init) ?? "over 200") ms", tile, 0, order: apart)
        }
        let together = [pair.numbers[1], pair.numbers[0]]
        _ = pair.ask("0")
        _ = pair.ask("1")
        _ = QuietFocus.take(pair.pid, window: together[0])
        expect("same app, float focused", pair, 1, order: together)
        _ = QuietFocus.take(pair.pid, window: together[1], from: together[0])
        expect("same app, tile takes the keyboard", pair, 0, order: together)
        _ = pair.ask("0")
        _ = lift(pair, 1, above: together)
        if pair.ask("s") != "0" { _ = QuietFocus.take(pair.pid, window: together[1], from: together[0]) }
        expect("same app, covered float put back", pair, 0, order: together)

        if let front { _ = QuietFocus.take(owner.processIdentifier, window: front) } else { owner.activate() }
        print(passed ? "PASS · the keyboard moves and the float stays above" : "FAIL · do not use these calls here")
        return passed
    }
}
