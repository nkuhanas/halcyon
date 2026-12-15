// Run as a CLI executable. No orders, registrations, requests for access or general pasteboard.
import AppKit
import UniformTypeIdentifiers

let fs = FileManager.default
let root = fs.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
try fs.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
defer { try? fs.removeItem(at: root) }
let files = ["a,b.txt", "file one.txt"].map { root.appendingPathComponent($0) }
for file in files { try Data("P0".utf8).write(to: file) }
let workspace = NSWorkspace.shared
func provider(_ url: URL?) -> String {
    guard let url else { return "none" }
    switch Bundle(url: url)?.bundleIdentifier {
    case "com.apple.finder": return "Finder"
    case "com.apple.Terminal": return "Terminal"
    default: return "other"
    }
}
print("default actual folder", provider(workspace.urlForApplication(toOpen: root)))
for type: UTType in [.folder, .directory] {
    print(type.identifier, provider(workspace.urlForApplication(toOpen: type)),
          "candidate count", workspace.urlsForApplications(toOpen: type).count)
}
print("NSFileViewer explicitly set", UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["NSFileViewer"] != nil)

let pb = NSPasteboard.withUniqueName()
defer { pb.releaseGlobally() }
precondition(pb.writeObjects(files as [NSURL]))
let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
precondition(urls?.map(\.path) == files.map(\.path))
print("private file URL round trip", urls?.count ?? 0)

let app = NSApplication.shared
_ = app.setActivationPolicy(.prohibited)
let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 160, height: 36),
                    styleMask: [.borderless, .nonactivatingPanel],
                    backing: .buffered, defer: true)
panel.ignoresMouseEvents = true
let button = NSButton(checkboxWithTitle: "Synthetic switch", target: nil, action: nil)
panel.contentView = button
button.setAccessibilityIdentifier("probe-switch")
precondition(!panel.isVisible && !panel.isKeyWindow)
let before = button.state
let accepted = button.accessibilityPerformPress()
print("before", before.rawValue, "after synchronous press", button.state.rawValue)
RunLoop.current.run(until: Date().addingTimeInterval(0.3))
print("in-process AX press", accepted, "changed", button.state != before,
      "after run loop", button.state.rawValue, "panel visible", panel.isVisible, "key", panel.isKeyWindow)
print("AX client trust preflight (no prompt)", AXIsProcessTrusted())
