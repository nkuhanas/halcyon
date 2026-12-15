// No AX prompts, activation, event posting, screen capture, or visible windows.
// The only AX targets are direct fixture children with a fresh process-specific marker.
import AppKit
import ApplicationServices
import SwiftUI
import Synchronization

private func now() -> UInt64 { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) }
private func report(_ fields: [String: Int]) {
    guard var data = try? JSONEncoder().encode(fields) else { exit(70) }
    data.append(10)
    FileHandle.standardOutput.write(data)
}
private func get(_ node: AXUIElement, _ key: String) -> CFTypeRef? {
    var result: CFTypeRef?
    guard AXUIElementCopyAttributeValue(node, key as CFString, &result) == .success else { return nil }
    return result
}
@MainActor private final class Editor: NSObject {
    let name: String
    let entry = NSTextField(string: "0")
    let apply = NSButton(title: "Apply", target: nil, action: nil)
    let receipt = NSTextField(labelWithString: "0")
    let chart = NSHostingView(rootView: Chart(revision: 0))
    let surface = Offscreen()
    var applied = 0
    var semanticUpdates = 0
    var errors = 0

    init(name: String) {
        self.name = name
        super.init()
        apply.target = self
        apply.action = #selector(commit)
    }
    @objc func commit() {
        applied += 1
        // Only the AX edit can supply this value. A press alone cannot advance the chart.
        guard let next = Int(entry.stringValue), (1...100_000).contains(next),
            receipt.stringValue != entry.stringValue
        else {
            errors += 1
            return
        }
        semanticUpdates += 1
        let content = Chart(revision: next)
        chart.rootView = content
        if surface?.check(content) != true { errors += 1 }
        receipt.stringValue = String(next)
    }

    func run() {
        let app = NSApplication.shared
        if app.activationPolicy() != .prohibited { _ = app.setActivationPolicy(.prohibited) }
        guard !app.isActive, app.activationPolicy() == .prohibited else { exit(71) }
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 260),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.ignoresMouseEvents = true
        app.finishLaunching()
        let items: [NSControl] = [entry, apply, receipt]
        for (i, view) in items.enumerated() {
            view.frame = NSRect(x: 4, y: 162 + i * 32, width: 300, height: 28)
            panel.contentView?.addSubview(view)
            view.setAccessibilityParent(app)
            view.setAccessibilityIdentifier(name + ".\(i)")
            view.cell?.setAccessibilityIdentifier(name + ".\(i)")
        }
        chart.frame = NSRect(x: 0, y: 0, width: 320, height: 160)
        panel.contentView?.addSubview(chart)
        guard surface?.check(chart.rootView) == true else { exit(72) }
        app.setAccessibilityChildren(items)
        let until = now() + 18_000_000_000
        let parent = getppid()
        repeat {
            RunLoop.current.run(until: Date().addingTimeInterval(.milliseconds))
            guard !panel.isVisible, !panel.isKeyWindow, !app.isActive else { exit(73) }
        } while applied < 32 && now() < until && parent == getppid()
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        guard !panel.isVisible, !panel.isKeyWindow, !app.isActive, let surface else { exit(74) }
        let elapsed = surface.durations.sorted()
        report([
            "presses": applied, "semanticUpdates": semanticUpdates, "pixelErrors": errors,
            "changed": surface.changed, "gpuTimestamps": surface.positiveGPUTimes,
            "renderP95us": elapsed.isEmpty ? 0 : Int(elapsed[(elapsed.count * 95 + 99) / 100 - 1] / 1000),
        ])
    }
}
extension TimeInterval {
    fileprivate static let milliseconds: TimeInterval = 0.005
}

@MainActor private func probe() throws {
    let trusted = AXIsProcessTrusted()
    var displays = UInt32()
    _ = CGGetActiveDisplayList(0, nil, &displays)
    let virtualTypes = [
        "CGVirtualDisplay", "CGVirtualDisplayDescriptor", "CGVirtualDisplayMode", "CGVirtualDisplaySettings",
    ]
    .filter { NSClassFromString($0) != nil }.count
    guard trusted else {
        report(["trusted": 0, "activeCount": Int(displays), "virtualTypes": virtualTypes])
        exit(77)
    }
    let workspace = NSWorkspace.shared
    let changes = Mutex(0)
    let center = workspace.notificationCenter
    let token = center.addObserver(
        forName: NSWorkspace.didActivateApplicationNotification,
        object: nil, queue: nil
    ) { @Sendable _ in changes.withLock { $0 += 1 } }
    defer { center.removeObserver(token) }
    guard let pointer = CGEvent(source: nil)?.location,
        let focus = workspace.frontmostApplication?.processIdentifier
    else { throw ProbeError.identity }
    let offset = Int.random(in: 1...10000) * 7 + 5
    let key = UUID().uuidString
    let child = Process()
    let pipe = Pipe()
    child.executableURL = Bundle.main.executableURL!
    child.arguments = ["--fixture", key]
    child.standardInput = FileHandle.nullDevice
    child.standardOutput = pipe
    try child.run()
    defer {
        if child.isRunning {
            child.terminate()
            child.waitUntilExit()
        }
    }
    let target = AXUIElementCreateApplication(child.processIdentifier)
    func owns(_ node: AXUIElement) -> Bool {
        var id: pid_t = 0
        return child.isRunning && AXUIElementGetPid(node, &id) == .success && id == child.processIdentifier
            && AXUIElementSetMessagingTimeout(node, 0.7) == .success
    }
    guard owns(target) else { throw ProbeError.identity }
    var nodes: [Int: AXUIElement] = [:]
    let end = now() + 9_000_000_000
    repeat {
        RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        guard child.isRunning else { break }
        guard let controls = get(target, kAXChildrenAttribute) as? [AXUIElement],
            controls.count == 3 && controls.allSatisfy(owns)
        else { continue }
        let leaves = controls.flatMap { get($0, kAXChildrenAttribute) as? [AXUIElement] ?? [] }
        for node in controls + leaves where owns(node) {
            guard let marker = get(node, kAXIdentifierAttribute) as? String else { continue }
            for i in 0...2 where marker == key + ".\(i)" {
                let expected = [kAXTextFieldRole, kAXButtonRole, kAXStaticTextRole][i]
                if get(node, kAXRoleAttribute) as? String == expected, nodes[i] == nil { nodes[i] = node }
            }
        }
    } while nodes.count < 3 && now() < end
    guard let editor = nodes[0], let button = nodes[1], let output = nodes[2] else {
        report([
            "trusted": 1, "identified": nodes.count,
            "fixtureExit": child.isRunning ? -1 : Int(child.terminationStatus),
        ])
        throw ProbeError.identity
    }
    var results = [
        "identified": nodes.count, "trusted": 1, "activeCount": Int(displays),
        "virtualTypes": virtualTypes, "set": 0, "readBack": 0, "verifiedReceipts": 0,
        "focusChanges": 0, "pointerChanges": 0, "pressFailures": 0,
    ]
    let synchronize = CommandLine.arguments.dropFirst().elementsEqual(["--cohort"])
    if synchronize {
        report(["ready": 1])
        var input = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
        guard poll(&input, 1, 5000) > 0, readLine() == "go" else { throw ProbeError.identity }
    }
    guard var lastPointer = CGEvent(source: nil)?.location,
        var lastFocus = workspace.frontmostApplication?.processIdentifier
    else { throw ProbeError.identity }
    results["setupPointerChanged"] = pointer == lastPointer ? 0 : 1
    results["setupFocusChanged"] = focus == lastFocus ? 0 : 1
    let began = now()
    var measured: [UInt64] = []
    for index in 1...32 {
        guard owns(editor), owns(button), owns(output),
            get(editor, kAXIdentifierAttribute) as? String == key + ".0",
            get(button, kAXIdentifierAttribute) as? String == key + ".1",
            get(output, kAXIdentifierAttribute) as? String == key + ".2"
        else { throw ProbeError.identity }
        let start = now()
        let value = String(offset + index * 13)
        if AXUIElementSetAttributeValue(editor, kAXValueAttribute as CFString, value as CFString) == .success
        {
            results["set"]! += 1
        }
        if get(editor, kAXValueAttribute) as? String == value { results["readBack"]! += 1 }
        let rc = AXUIElementPerformAction(button, kAXPressAction as CFString)
        if rc != .success {
            results["pressFailures"]! += 1
            break
        }
        while get(output, kAXValueAttribute) as? String != value && now() - start < 500_000_000 {
            RunLoop.current.run(until: Date().addingTimeInterval(0.002))
        }
        if get(output, kAXValueAttribute) as? String == value { results["verifiedReceipts"]! += 1 }
        measured.append(now() - start)
        guard let nextPointer = CGEvent(source: nil)?.location,
            let nextFocus = workspace.frontmostApplication?.processIdentifier
        else { throw ProbeError.identity }
        if nextFocus != lastFocus { results["focusChanges"]! += 1 }
        if nextPointer != lastPointer { results["pointerChanges"]! += 1 }
        lastFocus = nextFocus
        lastPointer = nextPointer
    }
    if synchronize { report(["began": Int(began), "ended": Int(now())]) }
    let until = now() + 2_000_000_000
    while child.isRunning && now() < until {
        RunLoop.current.run(until: Date().addingTimeInterval(0.01))
    }
    if child.isRunning { child.terminate() }
    child.waitUntilExit()
    results["teardownPointerChanged"] = lastPointer == CGEvent(source: nil)?.location ? 0 : 1
    results["teardownFocusChanged"] = lastFocus == workspace.frontmostApplication?.processIdentifier ? 0 : 1
    results["childExit"] = Int(child.terminationStatus)
    results["activations"] = changes.withLock { $0 }
    if let bytes = try pipe.fileHandleForReading.readToEnd(),
        let outcome = try? JSONDecoder().decode([String: Int].self, from: bytes)
    {
        results.merge(outcome) { _, v in v }
    }
    if measured.count >= 20 {
        results["actionP95us"] = Int(measured.sorted()[(measured.count * 95 + 99) / 100 - 1] / 1000)
    }
    report(results)
    guard results["changed"] == 32, results["verifiedReceipts"] == 32, results["pixelErrors"] == 0,
        results["pressFailures"] == 0, results["set"] == 32, results["readBack"] == 32,
        results["semanticUpdates"] == 32, results["gpuTimestamps"] == 33, results["childExit"] == 0
    else { throw ProbeError.verification }
}
enum ProbeError: Error { case identity, verification }
@main struct Background {
    @MainActor static func main() {
        if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--fixture",
            UUID(uuidString: CommandLine.arguments[2]) != nil
        {
            Editor(name: CommandLine.arguments[2]).run()
            return
        }
        do { try probe() } catch { exit(1) }
    }
}
