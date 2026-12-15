// Two copies of this binary only. No PID, bundle ID, external selector or output path argument.
import AppKit
import ApplicationServices
import Synchronization

private let marker = "gt-fixture-switch"
private let geometry = CGRect(x: 32, y: 24, width: 156, height: 32)

@MainActor private func child() {
    let app = NSApplication.shared
    if app.activationPolicy() != .prohibited { _ = app.setActivationPolicy(.prohibited) }
    guard app.activationPolicy() == .prohibited, !app.isActive else { exit(60) }
    let panel = NSPanel(
        contentRect: CGRect(x: 0, y: 0, width: 320, height: 160),
        styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: true)
    panel.ignoresMouseEvents = true
    app.finishLaunching()
    let box = NSButton(checkboxWithTitle: "Synthetic", target: nil, action: nil)
    box.frame = geometry
    panel.contentView!.addSubview(box)
    box.setAccessibilityParent(app)
    box.setAccessibilityIdentifier(marker)
    box.cell?.setAccessibilityIdentifier(marker)
    app.setAccessibilityChildren([box])
    let expires = now_ns() + 4_000_000_000
    repeat {
        RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        guard !panel.isKeyWindow, !panel.isVisible, !app.isActive, box.frame == geometry else { exit(61) }
    } while box.state != .on && now_ns() < expires
    guard box.state == .on else { exit(62) }
    // The colored stripe represents the confirmed value. This does not capture panel pixels.
    bench_begin("gpuEvidence", 1)
    let began = now_ns()
    let c = Canvas(1280, 720)
    guard c.draw(box.state == .on), c.transfer(true), c.encode(true) else { exit(63) }
    bench_sample(now_ns() - began)
    bench_end(1, 1, 0, 0, 0)
    RunLoop.current.run(until: Date().addingTimeInterval(0.15))
    guard !panel.isKeyWindow, !panel.isVisible, !app.isActive, box.frame == geometry, box.state == .on else {
        exit(64)
    }
}

private func get(_ el: AXUIElement, _ key: String) -> CFTypeRef? {
    var out: CFTypeRef?
    return AXUIElementCopyAttributeValue(el, key as CFString, &out) == .success ? out : nil
}

@MainActor private func exercise() throws {
    guard AXIsProcessTrusted() else {
        print("{\"preflight\":false}")
        return
    }
    let start = now_ns()
    let workspace = NSWorkspace.shared
    let changes = Mutex(0)
    let center = workspace.notificationCenter
    let obs = center.addObserver(
        forName: NSWorkspace.didActivateApplicationNotification,
        object: nil, queue: nil
    ) { @Sendable _ in changes.withLock { $0 += 1 } }
    defer { center.removeObserver(obs) }
    let pointer = CGEvent(source: nil)?.location
    let focus = workspace.frontmostApplication?.processIdentifier
    let pipe = Pipe()
    let p = Process()
    p.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
    p.arguments = ["--child"]
    p.standardOutput = pipe
    try p.run()
    let finished = DispatchSemaphore(value: 0)
    let signal = DispatchSource.makeProcessSource(
        identifier: p.processIdentifier, eventMask: .exit, queue: .global())
    // GCD owns this callback. Do not inherit the registering actor.
    signal.setEventHandler { @Sendable in finished.signal() }
    signal.resume()
    defer { signal.cancel() }
    let root = AXUIElementCreateApplication(p.processIdentifier)
    func owned(_ x: AXUIElement) -> Bool {
        var pid: pid_t = 0
        return p.isRunning && AXUIElementGetPid(x, &pid) == .success && pid == p.processIdentifier
            && AXUIElementSetMessagingTimeout(x, 0.25) == .success
    }
    guard owned(root) else { exit(65) }
    var choices: [AXUIElement] = []
    let deadline = now_ns() + 2_000_000_000
    repeat {
        RunLoop.current.run(until: Date().addingTimeInterval(0.015))
        guard let controls = get(root, kAXChildrenAttribute) as? [AXUIElement], controls.count == 1,
            controls.allSatisfy(owned)
        else { continue }
        let cells = controls.flatMap { get($0, kAXChildrenAttribute) as? [AXUIElement] ?? [] }
        choices = (controls + cells).filter {
            owned($0) && get($0, kAXIdentifierAttribute) as? String == marker
                && get($0, kAXRoleAttribute) as? String == kAXCheckBoxRole
        }
    } while choices.isEmpty && now_ns() < deadline
    guard choices.count == 1, let control = choices.first else { exit(68) }
    let ready = now_ns() - start
    measure("axIdentity", 100) { _ in
        owned(control) && get(control, kAXIdentifierAttribute) as? String == marker
            && get(control, kAXRoleAttribute) as? String == kAXCheckBoxRole
    }
    measure("axGeometry", 100) { _ in
        guard let pos = get(control, kAXPositionAttribute), let dim = get(control, kAXSizeAttribute),
            CFGetTypeID(pos) == AXValueGetTypeID(), CFGetTypeID(dim) == AXValueGetTypeID()
        else { return false }
        var pt = CGPoint.zero
        var size = CGSize.zero
        return AXValueGetValue(pos as! AXValue, .cgPoint, &pt)
            && AXValueGetValue(dim as! AXValue, .cgSize, &size)
            && size.width > 0 && size.height > 0 && pt.x.isFinite && pt.y.isFinite
    }
    var actions: CFArray?
    guard AXUIElementCopyActionNames(control, &actions) == .success,
        (actions as? [String])?.contains(kAXPressAction) == true, owned(control),
        get(control, kAXEnabledAttribute) as? Bool == true,
        (get(control, kAXValueAttribute) as? NSNumber)?.intValue == 0
    else { exit(69) }
    let t = now_ns()
    let r = AXUIElementPerformAction(control, kAXPressAction as CFString)
    var changed = false
    repeat {
        changed = owned(control) && (get(control, kAXValueAttribute) as? NSNumber)?.intValue == 1
        if !changed { RunLoop.current.run(until: Date().addingTimeInterval(0.005)) }
    } while !changed && now_ns() - t < 1_000_000_000
    let elapsed = now_ns() - t
    var notified = false
    repeat {
        RunLoop.current.run(until: Date().addingTimeInterval(0.005))
        notified = finished.wait(timeout: .now()) == .success
    } while !notified && now_ns() - t < 4_000_000_000
    p.waitUntilExit()
    guard notified, p.terminationStatus == 0, changed else { exit(70) }
    let report = pipe.fileHandleForReading.readDataToEndOfFile()
    guard report.count > 0 && report.count < 4096 else { exit(71) }
    FileHandle.standardOutput.write(report)
    let endpoint = CGEvent(source: nil)?.location
    let ptrUnchanged = pointer != nil && pointer == endpoint
    let distance =
        if let a = pointer, let b = endpoint { Int(hypot(a.x - b.x, a.y - b.y).rounded()) } else { -1 }
    let focusUnchanged = focus != nil && focus == workspace.frontmostApplication?.processIdentifier
    let activations = changes.withLock { $0 }
    print(
        "{\"readyNs\":\(ready),\"roundTripNs\":\(now_ns()-start),\"pressNs\":\(elapsed),\"axStatus\":\(r.rawValue),\"activationEvents\":\(activations),\"pointerSame\":\(ptrUnchanged),\"distance\":\(distance),\"frontSame\":\(focusUnchanged),\"childExit\":true}"
    )
}

@main struct Graphics {
    @MainActor static func main() throws {
        switch Array(CommandLine.arguments.dropFirst()) {
        case ["--child"]: child()
        case []: try exercise()
        default: exit(72)
        }
    }
}
