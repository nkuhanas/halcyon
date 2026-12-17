import AppKit
import DesktopProfile
import HalcyonAppearance
import PointerPolicy
import SettingsUI
import SuiteModel
import SwiftUI

@MainActor
private func fixture(_ palette: DesktopTheme) throws -> Preferences {
    let mouse = PointerTuning(speed: 37, acceleration: 0, reverseVertical: true)
    let input = try PointerPreferences(profile: "test", rules: [
        PointerRule(device: .init(.usbMouse, 6, 7), name: "Desk mouse", tuning: mouse),
        PointerRule(device: .init(.bluetoothMouse, 7, 6), name: "Travel mouse", tuning: mouse),
        PointerRule(device: .init(.builtInTrackpad, 0, 0), name: "Trackpad", tuning: PointerTuning(acceleration: 125)),
    ])
    let model = Preferences(input: input, theme: palette, outlined: true,
                            banks: [Array(1...10), Array(11...20)],
                            focusFollowsPointer: true, cursorFollowsWorkspace: true, shortcuts: 12)
    let keyboard = #"""
    {"version":1,"devices":[],"applications":{},"rules":[
      {"keys":["caps"],"allow":["any"],"emit":"hold.superKey"},
      {"keys":["leftCommand"],"allow":["any"],"emit":"hold.alt"},
      {"keys":["b"],"active":["superKey"],"emit":"wm.app.firefox"},
      {"keys":["b"],"require":["option"],"emit":"wm.app.firefox"},
      {"keys":["s"],"active":["superKey"],"emit":"capture.still"},
      {"keys":["r"],"active":["superKey"],"emit":"capture.video"},
      {"keys":["1"],"active":["alt"],"emit":"wm.workspace.1"},
      {"keys":["2"],"active":["alt"],"emit":"wm.workspace.2"},
      {"keys":["f"],"active":["superKey"],"emit":"wm.window.fullscreen"},
      {"keys":["w"],"active":["alt"],"emit":"wm.window.close"}
    ]}
    """#
    let image = try KeyboardPreferences(Data(keyboard.utf8), profile: "test",
        routes: ["workspace.1", "workspace.2", "window.fullscreen", "window.close", "app.firefox"])
    model.keyboard.receive(image)
    var report = KeyboardReport(profile: "fixture", revision: image.base, mode: .ready)
    report.devices = 1
    report.connected = true
    model.keyboard.report = report
    model.status = PointerStatus(profile: "qualification", settings: "", states: [.verified, .offline, .verified], wheel: .ready)
    model.recent = [
        ActivityNote(id: 2, app: "Input", title: "Settings applied", time: "14:21", issue: false),
        ActivityNote(id: 1, app: "Window Manager", title: "Missing display", time: "14:18", issue: true)
    ]
    return model
}

@MainActor
func settingsState() throws {
    let m = try fixture(.storm)
    m.keyboard.choose("capture.still")
    m.keyboard.choose("wm.app.firefox")
    check(m.keyboard.dirty && m.keyboard.draft?.replacements.count == 2, "two keyboard shortcuts swapped")
    m.keyboard.receive(m.keyboard.saved)
    check(m.keyboard.dirty && !m.keyboard.conflict, "incoming state preserves keyboard draft")
    m.keyboard.revert()
    check(!m.keyboard.dirty, "cancel keyboard changes")
    var submissions = [PointerPreferences]()
    m.onSave = { submissions.append($0) }
    m.submit()
    check(m.ready && !m.dirty && submissions.isEmpty, "read-only until edited")
    m.edit(1) { $0.acceleration = 321 }
    m.edit(2) { $0.reverseVertical = true }
    check(!m.dirty && m.message != nil, "bad values")
    m.edit(0) { $0.speed = 58 }
    m.edit(2) { $0.acceleration = 20 }
    m.section = .appearance
    m.theme = .ivory
    m.status = nil
    m.selected = 1
    check(m.dirty && m.changes == 2 && m.canSave, "draft survives live changes")
    m.revert()
    check(m.draft == m.saved && !m.canSave, "discard")
    m.edit(1) { $0.speed = 30 }
    m.conflict = true
    m.submit()
    check(!m.canSave && submissions.isEmpty, "stale save blocked")
    m.conflict = false
    m.submit()
    m.submit()
    m.revert()
    m.edit(0) { $0.speed = 13 }
    check(m.saving && submissions == [m.draft] && m.draft.values[0] == m.saved.values[0], "one atomic draft")
    m.replace(submissions[0])
    check(!m.dirty && !m.saving && m.saved.values[1].speed == 30 && m.theme == .ivory, "commit")
    var retries = 0
    m.onRetry = { retries += 1; return true }
    m.status = PointerStatus(profile: "qualification", settings: "", states: [.verified, .offline, .verified],
                             wheel: .needsAccess)
    m.retry()
    m.edit(0) { $0.speed = 22 }
    m.retry()
    check(retries == 1 && submissions.count == 1, "retry cannot apply a draft")
    m.unavailable(profileChanged: false)
    m.retry()
    m.submit()
    check(m.conflict && m.dirty && !m.canRetry && !m.canSave && m.theme == .ivory,
          "an unreadable store fences device changes without losing the editor")
    m.revert()
    m.replace(submissions[0])
    check(!m.conflict && m.draft == m.saved, "editor resumes after readback")
    let files = m.files
    files.candidates = ["Preview", "Reader"]
    files.current = "Preview"
    files.selected = 0
    check(!files.canApply, "current default is inert")
    files.selected = 1
    check(files.canApply, "explicit different handler")
    files.busy = true
    check(!files.canApply, "no duplicate association requests")
    files.busy = false
    files.selected = 2
    check(!files.canApply, "stale row")
    print("PASS · settings draft, invalid edits, conflict, pending save and live state retention")
}

@MainActor
func renderSettings(_ folder: URL) throws {
    let app = NSApplication.shared
    _ = app.setActivationPolicy(.prohibited)
    check(tryDirectory(folder), "use a private fixture directory")
    var total = 0
    for palette in DesktopTheme.allCases {
        let m = try fixture(palette)
        for (index, page) in SettingsUI.Section.allCases.enumerated() {
            m.section = page
            for (sizeIndex, size) in [SettingsSheet.initial, SettingsSheet.minimum].enumerated() {
                if page == .power || page == .system {
                    m.services.now = 2_000_000_000
                    var reading = MachineReading()
                    reading.power.sampled = m.services.now
                    reading.power.disabled = false
                    reading.power.lidClosed = false
                    reading.power.percent = 76
                    reading.power.supply = .adapter
                    reading.power.charging = true
                    reading.power.state = sizeIndex == 0 ? .normal : .held
                    if sizeIndex != 0 {
                        reading.power.systemHeld = true
                        reading.power.hold = Hold(kind: .system, duration: .hour, now: m.services.now)
                    }
                    reading.system.planID = UUID()
                    reading.system.apps = [
                        LoginItem(label: "Notes", running: false),
                        LoginItem(label: "Sync", running: true)
                    ]
                    reading.system.network = .wifi
                    reading.system.tunnel = .exitOnline
                    reading.system.networkSample = m.services.now
                    reading.system.tunnelSample = m.services.now
                    reading.system.loginEnabled = true
                    reading.system.configured = true
                    reading.system.canRestore = true
                    m.services.machine = reading
                }
                if page == .clipboard {
                    var state = ClipboardReading()
                    if sizeIndex == 0 {
                        state.mode = .active
                        state.recent = [ClipPreview(id: UUID(), label: "Project notes", count: 0),
                                        ClipPreview(id: UUID(), label: "garden.png", count: 3),
                                        ClipPreview(id: UUID(), label: "Rain on glass", count: 0)]
                        state.count = state.recent.count
                    }
                    m.services.clipboard = state
                }
                if page == .files {
                    m.files.installed = true
                    m.files.handlesFolders = sizeIndex == 0
                    m.files.folders = m.files.handlesFolders ? "Yazi via Halcyon Files" : "Finder"
                    m.files.revealsInYazi = true
                    if sizeIndex == 1 {
                        m.files.kind = "PDF document  ·  .pdf"
                        m.files.current = "Preview"
                        m.files.candidates = ["Preview", "Reader"]
                        m.files.selected = 1
                    }
                }
                m.selected = sizeIndex == 0 ? 0 : 2
                if sizeIndex == 0 { m.edit(0) { $0.speed = 45 } } else { m.revert() }
                let frame = CGRect(origin: .zero, size: size)
                let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: true)
                window.isReleasedWhenClosed = false
                let view = NSHostingView(rootView: SettingsSheet(m))
                window.contentView = view
                view.frame = frame
                view.layoutSubtreeIfNeeded()
                check(!window.isVisible && !window.isKeyWindow && view.bounds.size == size, "private render geometry")
                guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width),
                    pixelsHigh: Int(size.height), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                    isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
                else { throw PointerFailure.storage }
                view.cacheDisplay(in: frame, to: rep)
                guard let data = rep.representation(using: .png, properties: [:]), data.count > 20_000
                else { throw PointerFailure.storage }
                try data.write(to: folder.appendingPathComponent("\(palette.rawValue)-\(index)-\(sizeIndex).png"))
                window.close()
                total += 1
            }
        }
    }
    print("PASS · \(total) offscreen Settings renders across all pages, sizes and palettes")
}

private func tryDirectory(_ url: URL) -> Bool {
    (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
}
