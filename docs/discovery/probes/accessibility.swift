// A hidden, synthetic AX hierarchy in a child of this executable. No PID or selector input.
import AppKit
import ApplicationServices

let identifier = "probe-switch"
func require(_ ok: Bool, _ message: String) {
    if !ok {
        FileHandle.standardError.write(Data(("Failed: " + message + "\n").utf8))
        exit(1)
    }
}

func fixture(_ count: Int) {
    let app = NSApplication.shared
    if app.activationPolicy() != .prohibited { _ = app.setActivationPolicy(.prohibited) }
    require(app.activationPolicy() == .prohibited && !app.isActive, "activation policy")
    let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 160, height: 72),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    panel.ignoresMouseEvents = true
    app.finishLaunching()
    let boxes = (0..<count).map { index in
        let box = NSButton(checkboxWithTitle: "Synthetic", target: nil, action: nil)
        box.frame.origin = CGPoint(x: 0, y: 32 * index)
        panel.contentView?.addSubview(box)
        box.setAccessibilityParent(app)
        box.setAccessibilityIdentifier(identifier)
        box.cell?.setAccessibilityIdentifier(identifier)
        return box
    }
    // Explicitly expose only the test controls. An unordered panel is not normally discoverable.
    app.setAccessibilityChildren(boxes)
    let deadline = ProcessInfo.processInfo.systemUptime + 2.5
    repeat {
        RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        require(!panel.isVisible && !panel.isKeyWindow && !app.isActive, "unexpected presentation")
    } while ProcessInfo.processInfo.systemUptime < deadline
    require(boxes.filter { $0.state == .on }.count == (count == 1 ? 1 : 0), "child readback")
}

func read(_ el: AXUIElement, _ attribute: String) -> CFTypeRef? {
    var value: CFTypeRef?
    let result = AXUIElementCopyAttributeValue(el, attribute as CFString, &value)
    return result == .success ? value : nil
}

func trial(_ count: Int) throws {
    let child = Process()
    child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
    child.arguments = [count == 1 ? "--one" : "--two"]
    try child.run()
    let root = AXUIElementCreateApplication(child.processIdentifier)
    func ours(_ el: AXUIElement) -> Bool {
        var pid: pid_t = 0
        return child.isRunning && AXUIElementGetPid(el, &pid) == .success &&
            pid == child.processIdentifier && AXUIElementSetMessagingTimeout(el, 0.25) == .success
    }
    require(ours(root), "child root")
    let deadline = ProcessInfo.processInfo.systemUptime + 1.5
    var candidates: [AXUIElement] = []
    repeat {
        Thread.sleep(forTimeInterval: 0.04)
        guard let controls = read(root, kAXChildrenAttribute) as? [AXUIElement],
              controls.count == count, controls.allSatisfy(ours) else { continue }
        let cells = controls.flatMap { read($0, kAXChildrenAttribute) as? [AXUIElement] ?? [] }
        candidates = (controls + cells).filter {
            ours($0) && read($0, kAXIdentifierAttribute) as? String == identifier &&
                read($0, kAXRoleAttribute) as? String == kAXCheckBoxRole
        }
    } while candidates.count != count && ProcessInfo.processInfo.systemUptime < deadline
    require(candidates.count == count, "expected semantic matches")
    if candidates.count == 1, let target = candidates.first {
        var actions: CFArray?
        require(AXUIElementCopyActionNames(target, &actions) == .success &&
                (actions as? [String])?.contains(kAXPressAction) == true, "press not advertised")
        require(read(target, kAXEnabledAttribute) as? Bool == true &&
                (read(target, kAXValueAttribute) as? NSNumber)?.intValue == 0 && ours(target),
                "stale or disabled control")
        let status = AXUIElementPerformAction(target, kAXPressAction as CFString)
        Thread.sleep(forTimeInterval: 0.3)
        require(ours(target) && (read(target, kAXValueAttribute) as? NSNumber)?.intValue == 1,
                "parent readback")
        print("one match, AXPress status", status.rawValue, "value 0 -> 1")
    } else {
        print("ambiguous, no press")
    }
    child.waitUntilExit()
    require(child.terminationStatus == 0, "child validation")
}

switch Array(CommandLine.arguments.dropFirst()) {
case ["--one"]: fixture(1)
case ["--two"]: fixture(2)
case []:
    guard AXIsProcessTrusted() else { print("SKIP no preexisting AX trust"); exit(0) }
    do {
        try trial(1)
        try trial(2)
        print("PASS both children stayed hidden, non-key and inactive at checks")
    } catch {
        require(false, "spawn fixture")
    }
default: require(false, "no arguments accepted")
}
