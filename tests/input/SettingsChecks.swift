import AppKit
import DesktopProfile
import HalcyonAppearance
import PointerPolicy
import SettingsUI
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
