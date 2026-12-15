// A real SwiftUI control and a custom Canvas behind the same never-ordered hosting
// view. Compare their exported AX surfaces with a positive AppKit control.
import AppKit
import ApplicationServices
import SwiftUI

private func now() -> UInt64 { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) }
private func pump(_ seconds: TimeInterval) {
    RunLoop.current.run(until: Date().addingTimeInterval(seconds))
}

@MainActor private final class Example: NSObject {
    private let output = NSTextField(labelWithString: "ready")
    private var a = 0, b = 0
    @objc private func native() {
        a += 1
        output.stringValue = "a\(a)"
    }
    private func hosted() {
        b += 1
        output.stringValue = "b\(b)"
    }

    func run(key: String) {
        let app = NSApplication.shared
        if app.activationPolicy() != .prohibited { _ = app.setActivationPolicy(.prohibited) }
        guard app.activationPolicy() == .prohibited, !app.isActive else { exit(71) }
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 280, height: 220),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.ignoresMouseEvents = true
        app.finishLaunching()
        let view = NSHostingView(
            rootView: VStack {
                Button("Apply") { [weak self] in self?.hosted() }
                    .accessibilityIdentifier(key + ".button")
                Canvas { context, _ in
                    context.fill(Path(CGRect(x: 2, y: 2, width: 16, height: 12)), with: .color(.green))
                }.frame(width: 80, height: 20).accessibilityIdentifier(key + ".drawing")
            })
        view.frame = NSRect(x: 0, y: 90, width: 280, height: 130)
        let positive = NSButton(title: "Check", target: self, action: #selector(native))
        positive.frame = NSRect(x: 0, y: 0, width: 270, height: 40)
        output.frame = NSRect(x: 0, y: 45, width: 270, height: 40)
        let controls: [NSView] = [positive, output, view]
        for (name, control) in zip(["check", "receipt", "host"], controls) {
            panel.contentView?.addSubview(control)
            control.setAccessibilityParent(app)
            control.setAccessibilityIdentifier(key + "." + name)
            (control as? NSControl)?.cell?.setAccessibilityIdentifier(key + "." + name)
        }
        // Expose the root because the NSPanel is intentionally absent from AXWindows.
        // SwiftUI alone decides which descendants are exported under it.
        view.layoutSubtreeIfNeeded()
        app.setAccessibilityChildren(controls)
        let parent = getppid()
        let deadline = now() + 10_000_000_000
        var signal = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
        repeat {
            pump(0.005)
            guard !panel.isVisible, !panel.isKeyWindow, !app.isActive else { exit(72) }
        } while parent == getppid() && now() < deadline && poll(&signal, 1, 0) == 0
        guard a == 8 && (b == 0 || b == 8) else { exit(73) }
    }
}

private func property<T>(_ target: AXUIElement, _ name: String) -> T? {
    var result: CFTypeRef?
    guard AXUIElementCopyAttributeValue(target, name as CFString, &result) == .success else { return nil }
    return result as? T
}

@MainActor private func scenario() throws {
    guard AXIsProcessTrusted() else { exit(77) }
    let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
    let pointer = CGEvent(source: nil)?.location
    let proc = Process()
    let control = Pipe()
    let id = UUID().uuidString
    proc.executableURL = Bundle.main.executableURL
    proc.arguments = ["--own-fixture", id]
    proc.standardInput = control
    proc.standardOutput = FileHandle.nullDevice
    try proc.run()
    defer {
        if proc.isRunning {
            proc.terminate()
            proc.waitUntilExit()
        }
    }
    func owned(_ item: AXUIElement) -> Bool {
        var pid: pid_t = 0
        return proc.isRunning && AXUIElementGetPid(item, &pid) == .success && pid == proc.processIdentifier
            && AXUIElementSetMessagingTimeout(item, 0.3) == .success
    }
    func identified(_ node: AXUIElement, _ name: String) -> Bool {
        owned(node) && property(node, kAXIdentifierAttribute) == id + "." + name
    }
    func exportsPress(_ node: AXUIElement) -> Bool {
        var actions: CFArray?
        return AXUIElementCopyActionNames(node, &actions) == .success
            && (actions as? [String])?.contains(kAXPressAction) == true
    }
    let target = AXUIElementCreateApplication(proc.processIdentifier)
    var entries: [String: AXUIElement] = [:]
    var proxies = 0
    let deadline = now() + 3_000_000_000
    repeat {
        pump(0.05)
        var nodes = [target]
        var index = 0
        var next: [String: AXUIElement] = [:]
        proxies = 0
        while index < nodes.count, nodes.count <= 64 {
            let node = nodes[index]
            index += 1
            guard owned(node) else { continue }
            if let key: String = property(node, kAXIdentifierAttribute), key.hasPrefix(id + ".") {
                let name = String(key.dropFirst(id.count + 1))
                // NSControl and its cell can share a marker. A container with
                // AXUnknown is not the actionable AXButton or the receipt text.
                let role: String? = property(node, kAXRoleAttribute)
                let expected = [
                    "check": kAXButtonRole, "receipt": kAXStaticTextRole, "button": kAXButtonRole,
                ]
                if let expected = expected[name], expected != role {
                    proxies += 1
                } else {
                    guard next[name] == nil || CFEqual(next[name], node) else { exit(74) }
                    next[name] = node
                }
            }
            if let children: [AXUIElement] = property(node, kAXChildrenAttribute) {
                nodes += children
            }
        }
        guard nodes.count <= 64 else { exit(75) }
        entries = next
        if entries["check"] != nil && entries["receipt"] != nil && entries["button"] != nil
            && entries["drawing"] != nil
        {
            break
        }
    } while now() < deadline && proc.isRunning
    guard let receipt = entries["receipt"] else { exit(76) }
    var counts: [String: Int] = ["rejectedProxies": proxies]
    for (name, prefix) in [("check", "a"), ("button", "b"), ("drawing", "c")] {
        counts[name + "Found"] = entries[name] == nil ? 0 : 1
        counts[name + "Press"] = 0
        counts[name + "Verified"] = 0
        guard let candidate = entries[name], identified(candidate, name), exportsPress(candidate) else {
            continue
        }
        counts[name + "Press"] = 1
        guard name != "drawing", property(candidate, kAXRoleAttribute) == kAXButtonRole else { continue }
        for i in 1...8 {
            guard identified(candidate, name), identified(receipt, "receipt"),
                AXUIElementPerformAction(candidate, kAXPressAction as CFString) == .success
            else { exit(78) }
            let end = now() + 200_000_000
            repeat {
                pump(0.002)
            } while property(receipt, kAXValueAttribute) != prefix + String(i) && now() < end
            guard property(receipt, kAXValueAttribute) == prefix + String(i) else { exit(79) }
            counts[name + "Verified"]! += 1
        }
    }
    try control.fileHandleForWriting.close()
    proc.waitUntilExit()
    guard proc.terminationStatus == 0, counts["checkVerified"] == 8 else { exit(80) }
    counts["childExited"] = 1
    counts["endFocusDifferent"] = front == NSWorkspace.shared.frontmostApplication?.processIdentifier ? 0 : 1
    counts["endPointerDifferent"] = pointer == CGEvent(source: nil)?.location ? 0 : 1
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    print(String(decoding: try encoder.encode(counts), as: UTF8.self))
}

@main struct Semantics {
    @MainActor static func main() throws {
        if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--own-fixture" {
            Example().run(key: CommandLine.arguments[2])
        } else if CommandLine.arguments.count == 1 {
            try scenario()
        } else {
            exit(64)
        }
    }
}
