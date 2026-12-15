// Input is a list of AeroSpace window ID, PID and workspace visibility triples. No titles, AX writes or image capture.
// Limit AX to existing Ghostty windows. Skip AX without preexisting trust.
import AppKit
import ApplicationServices

struct Owner: Hashable {
    let window: Int
    let pid: pid_t
}
var managed = Set<Owner>()
var visible = Set<Owner>()
while let line = readLine() {
    let fields = line.split(separator: "\t")
    guard fields.count == 3, let shown = Bool(String(fields[2])), let id = Int(fields[0]), let pid = pid_t(fields[1]), pid > 1,
          id > 0 else { fatalError("Malformed observation") }
    let owner = Owner(window: id, pid: pid)
    managed.insert(owner)
    if shown { visible.insert(owner) }
}
precondition(!managed.isEmpty)
let began = ProcessInfo.processInfo.systemUptime
guard let list = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements],
                                            kCGNullWindowID) as? [[String: Any]],
      !list.isEmpty else { fatalError("No CG data") }
var frames: [Owner: CGRect] = [:]
var onScreen = Set<Owner>()
for item in list {
    guard let pid = item[kCGWindowOwnerPID as String] as? NSNumber,
          let id = item[kCGWindowNumber as String] as? NSNumber,
          let raw = item[kCGWindowBounds as String] as? [String: Any],
          let bounds = CGRect(dictionaryRepresentation: raw as CFDictionary) else { continue }
    let key = Owner(window: id.intValue, pid: pid.int32Value)
    if managed.contains(key) {
        frames[key] = bounds
        if item[kCGWindowIsOnscreen as String] as? Bool == true { onScreen.insert(key) }
    }
}
func ms(_ start: Double) -> Double {
    ((ProcessInfo.processInfo.systemUptime - start) * 10000).rounded() / 10
}
print("WM count", managed.count, "CG exact", frames.count,
      "workspace visible", visible.count, "CG onscreen flag", onScreen.count,
      "CG only", onScreen.subtracting(visible).count, "ms", ms(began))
guard AXIsProcessTrusted() else { print("AX skipped"); exit(0) }
func get(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
    var value: CFTypeRef?
    let status = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
    return status == .success ? value : nil
}
let startAX = ProcessInfo.processInfo.systemUptime
var apps = 0, windows = 0, failed = 0, readable = 0, unique = 0, many = 0
for app in NSRunningApplication.runningApplications(withBundleIdentifier: "com.mitchellh.ghostty") {
    let pid = app.processIdentifier
    let owned = frames.filter { $0.key.pid == pid }
    guard !owned.isEmpty, apps < 4 else { continue }
    apps += 1
    let client = AXUIElementCreateApplication(pid)
    guard AXUIElementSetMessagingTimeout(client, 0.2) == .success,
          let items = get(client, kAXWindowsAttribute) as? [AXUIElement] else { failed += 1; continue }
    for element in items.prefix(8) {
        windows += 1
        var point = CGPoint.zero, size = CGSize.zero
        guard AXUIElementSetMessagingTimeout(element, 0.2) == .success,
              let pos = get(element, kAXPositionAttribute), CFGetTypeID(pos) == AXValueGetTypeID(),
              let dim = get(element, kAXSizeAttribute), CFGetTypeID(dim) == AXValueGetTypeID(),
              AXValueGetValue(pos as! AXValue, .cgPoint, &point),
              AXValueGetValue(dim as! AXValue, .cgSize, &size) else { continue }
        readable += 1
        let matches = owned.values.filter { $0 == CGRect(origin: point, size: size) }
        if matches.count == 1 { unique += 1 }
        if matches.count > 1 { many += 1 }
    }
}
print("Ghostty apps", apps, "list errors", failed, "windows", windows, "frames", readable,
      "one exact candidate", unique, "multiple", many, "ms", ms(startAX))
