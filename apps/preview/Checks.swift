import DesktopPresentation
import CoreGraphics
import Foundation
import OfflineDesktop

// Interact through the same hit regions, keyboard controller and state owner as
// the AppKit view, without constructing native events, windows or an app object.
struct Checks {
    let view: Preview

    init(canvas: Bitmap, supportsShadow: Bool = false) {
        view = Preview(supportsShadow: supportsShadow)
        self.canvas = canvas
    }
    let canvas: Bitmap
    var scene: DesktopScene { view.scene }

    // Sample only the inside of the primary button on the 1× sRGB bitmap.
    // The rounded corners and focus outlines cannot supply the contrast.
    private static func checkLabel(_ bitmap: Bitmap, _ view: Preview, shadow: Bool) throws {
        let action: Action = shadow ? .plan(.split(.right)) : .dispatch(.playPause)
        guard let target = view.targets.first(where: { $0.action == action }) else {
            throw PreviewError("Missing primary action")
        }
        func linear(_ value: UInt8) -> Double {
            let x = Double(value) / 255
            return x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
        }
        let box = target.frame.insetBy(dx: 10, dy: 8)
        defer { view.hover(nil) }
        for over in [false, true] {
            if over {
                view.hover(CGPoint(x: box.midX, y: box.midY))
                bitmap.draw(view)
            }
            guard let image = bitmap.context.makeImage(), let bytes = image.dataProvider?.data,
                  CGRect(origin: .zero, size: bitmap.size).contains(box), !box.isEmpty else {
                throw PreviewError("Unmeasurable label")
            }
            let pixels = bytes as Data
            guard image.bitsPerPixel == 32, image.width == Int(bitmap.size.width),
                  image.height == Int(bitmap.size.height), pixels.count >= image.bytesPerRow * image.height
            else { throw PreviewError("Unexpected theme bitmap dimensions") }
            var light = 0.0, dark = 1.0
            for y in Int(box.minY)..<Int(box.maxY) {
                for x in Int(box.minX)..<Int(box.maxX) {
                    let i = y * image.bytesPerRow + 4 * x
                    let luminance = 0.2126 * linear(pixels[i + 2]) + 0.7152 * linear(pixels[i + 1])
                        + 0.0722 * linear(pixels[i])
                    light = max(light, luminance)
                    dark = min(dark, luminance)
                }
            }
            let ratio = (light + 0.05) / (dark + 0.05)
            guard ratio >= 4.5 else {
                throw PreviewError("Low primary label contrast \(ratio) on \(action), hover \(over)")
            }
        }
    }

    static func themes(to path: String? = nil) throws {
        let directory = path.map { URL(fileURLWithPath: $0, isDirectory: true) }
        if let directory { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
        let bitmap = try Bitmap()
        for shadow in [false, true] {
            let runner = Checks(canvas: bitmap, supportsShadow: shadow)
            let view = runner.view
            if shadow {
                bitmap.draw(view)
                try runner.click(.open(.source))
                try runner.click(.mode(.fixture))
                let candidates = view.shadow?.scene.snapshot?.windows.filter { $0.eligible } ?? []
                guard let first = candidates.first,
                      let second = candidates.dropFirst().first(where: { $0.display == first.display })
                else { throw PreviewError("No pair for theme check") }
                try runner.click(.plan(.toggle(first.id)))
                try runner.click(.plan(.toggle(second.id)))
                try runner.click(.plan(.split(.right)))
                guard view.shadow?.scene.phase == .proposed else { throw PreviewError("No themed draft") }
                view.hover(nil)
            } else {
                view.send(.scenario(.revocation))
                for _ in 1...23 { view.send(.next) }
            }
            bitmap.draw(view)
            let actions = view.targets, scene = view.scene, draft = view.shadow?.scene
            var results = Set<Data>()
            var firstPixels: Data?
            for theme in Preview.themes {
                view.setTheme(theme)
                bitmap.draw(view)
                guard view.targets == actions, !actions.isEmpty, scene == view.scene,
                      draft?.rows == view.shadow?.scene.rows, draft?.selected == view.shadow?.scene.selected,
                      draft?.phase == view.shadow?.scene.phase,
                      let pixels = bitmap.context.makeImage()?.dataProvider?.data,
                      results.insert(pixels as Data).inserted else {
                    throw PreviewError("Theme lost a target or failed to repaint")
                }
                if firstPixels == nil { firstPixels = pixels as Data }
                if let directory {
                    let name = theme + (shadow ? "-shadow" : "-offline")
                    try bitmap.write(directory.appendingPathComponent(name + ".png"))
                }
                try checkLabel(bitmap, view, shadow: shadow)
            }
            if let initial = Preview.themes.first {
                view.setTheme(initial)
                bitmap.draw(view)
                guard let pixels = bitmap.context.makeImage()?.dataProvider?.data, pixels as Data == firstPixels
                else { throw PreviewError("Theme round trip changed the preview") }
            }
        }
        print("PASS · theme round trip preserves delegation, shadow split, controls and pixels")
    }

    static func run() throws {
        try Checks(canvas: Bitmap(width: 1040, height: 660)).presentation()
        try Checks(canvas: Bitmap(width: 1296, height: 784, scale: 2)).presentation()
        try Checks(canvas: Bitmap()).resizing()
        try Checks(canvas: Bitmap()).editing()
        try Checks(canvas: Bitmap()).delegation()
        try Checks(canvas: Bitmap()).deviceChange()
        try Checks(canvas: Bitmap()).playback()
        try Checks(canvas: Bitmap(width: 1040, height: 660)).incremental()
        try Checks(canvas: Bitmap(width: 1296, height: 784, scale: 2)).incremental()
        print("PASS · native drawing, notch, hit map, palette, editing, allocation and scenario replay")
    }

    func require(_ valid: @autoclosure () -> Bool, _ message: String) throws {
        if !valid() { throw PreviewError("\(message) • \(scene.scenario.rawValue) t\(scene.tick)") }
    }

    func center(_ action: Action) throws -> CGPoint {
        for item in view.targets where item.action == action {
            let point = CGPoint(x: item.frame.midX, y: item.frame.midY)
            if view.find(point)?.action == action { return point }
        }
        throw PreviewError("Missing hit target \(action) in \(String(describing: view.panel))")
    }

    func click(_ action: Action) throws {
        let point = try center(action)
        view.mouseDown(point)
        view.mouseUp(point)
        canvas.draw(view)
    }

    func press(_ key: Preview.Key) throws {
        try require(view.key(key), "Unhandled local key")
        canvas.draw(view)
    }

    func invariant() throws {
        try require(view.type.count <= TypeCache.capacity, "Glyph cache exceeded its bound")
        let box = CGRect(origin: .zero, size: canvas.size)
        for control in view.targets {
            try require(box.contains(control.frame), "Control outside canvas \(control.label)")
            if control.action == .dismiss || control.action == .inert { continue }
            let point = CGPoint(x: control.frame.midX, y: control.frame.midY)
            try require(view.find(point)?.action == control.action, "Control covered \(control.label)")
        }
    }

    private func presentation() throws {
        canvas.draw(view)
        try invariant()
        let first = view.targets
        let bytes = canvas.context.bytesPerRow * canvas.context.height
        guard let base = canvas.context.data else { throw PreviewError("No software pixels") }
        let raster = Data(bytes: base, count: bytes)
        canvas.draw(view)
        try require(raster == Data(bytes: base, count: bytes) && view.targets == first, "Render changed under replay")
        try require(raster.contains { $0 > 230 } && raster.contains { $0 < 40 }, "Empty bitmap")
        let layout = Surface(view: view, canvas: Canvas(context: canvas.context, type: view.type), size: canvas.size)
        let key = String(repeating: "A08g", count: 42)
        let chunks = layout.c.wrapped(key, maxWidth: 270, size: 13)
        try require(chunks.joined() == key && chunks.allSatisfy { layout.c.width($0, 13) <= 270 }, "Lost receipt text")
        for (index, display) in scene.displays.enumerated() where !display.agent {
            let frame = layout.screenBox(index)
            let width = ceil(CGFloat(display.notch * display.scale) * frame.width / CGFloat(display.width))
            let notch = CGRect(x: frame.midX - width / 2, y: frame.minY, width: width, height: Surface.railHeight)
            let rail = CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: Surface.railHeight)
            var count = 0
            for target in view.targets where rail.contains(target.frame) {
                if case .dispatch(.run(.select)) = target.action { count += 1 }
                try require(width == 0 || !notch.intersects(target.frame), "Notch covers \(target.label)")
            }
            try require(count == 10 && Surface.railHeight == 34, "Workspace rail coverage")
        }
        let prior = scene
        view.mouseDown(try center(.dispatch(.run(.close))))
        view.mouseUp(try center(.dispatch(.run(.newWindow))))
        try require(scene == prior, "Press escaped its original target")
        for sheet: Panel in [.scenarios, .telemetry, .send, .split, .agent, .history, .palette] {
            try click(.open(sheet))
            try invariant()
            try require(view.panel == sheet, "Panel did not open")
            try press(.escape)
        }
        if let id = scene.displays.first?.generation {
            let tree = Panel.tree(id)
            try click(.open(tree))
            try require(view.panel == tree, "Tree inspector targeted the wrong display")
            try press(.escape)
        }
        try require(scene == prior, "Opening inspectors changed the desktop")
        try click(.open(.telemetry))
        try click(.dispatch(.run(.volume(2))))
        try require(scene.metrics.first { $0.module == .volume }?.value == "44%", "Shared volume update lost")
        try click(.dispatch(.reset))
        try require(scene == prior, "Reset failed to restore the provider seed")
        try press(.commands)
        try press(.text("workspace"))
        try require(!view.items.isEmpty, "Palette lost workspace commands")
        try click(.paletteMode(chords: true))
        try require(view.items.count == 83, "Missing physical emissions")
        try click(.page(1))
        try require(view.row == Preview.pageSize, "Palette page failed")
        try press(.up)
        try require(view.row == Preview.pageSize - 1, "Palette selection failed")
        view.scroll(10_000)
        canvas.draw(view)
        try invariant()
        try require(view.row == 82, "Palette failed to reach final emission")
        try press(.text("Caps+B"))
        try require(view.items.first?.warning != nil, "Unsupported browser route appears enabled")
        try press(.enter)
        try require(scene == prior && view.panel == .palette, "Disabled chord ran")
        try press(.escape)
        try press(.tab)
        try require(view.keyboard?.action == .open(.scenarios), "Tab skipped scenario selection")
        try press(.enter)
        try require(view.panel == .scenarios, "Tab and Return did not open the scenarios")
        try press(.escape)
        try press(.commands)
        try click(.paletteMode(chords: true))
        try press(.text("Option+1"))
        try press(.enter)
        try require(scene.selectedSlot == 11, "Simulated emission missed the registry")
        try press(.commands)
        try press(.text("workspace.4"))
        try press(.enter)
        try require(scene.selectedSlot == 4, "Palette did not share the registry with simulated chords")
    }

    private func resizing() throws {
        canvas.draw(view)
        let menu = Action.open(.scenarios)
        let point = try center(menu)
        view.mouseDown(point)
        view.invalidateInput()
        try require(view.find(point) == nil && view.pressed == nil, "Resize retained obsolete hit targets")
        let smaller = try Bitmap(width: 1296, height: 704)
        smaller.draw(view)
        // This target has the same action and coordinates in both layouts.
        try require(view.find(point)?.action == menu, "Missing stationary menu after resize")
        view.mouseUp(point)
        try require(view.panel == nil, "A press survived layout replacement")
        view.mouseDown(point)
        view.mouseUp(point)
        try require(view.panel == .scenarios, "Fresh menu press failed after resize")
    }

    private func editing() throws {
        canvas.draw(view)
        let slot = 4
        try click(.dispatch(.run(.select(slot))))
        try require(scene.selectedSlot == slot, "Slot activation")
        try click(.dispatch(.run(.newWindow)))
        guard let initial = scene.selectedWindow else { throw PreviewError("New window was not selected") }
        try click(.open(.split))
        try click(.dispatch(.run(.split(.right))))
        guard let target = scene.selectedWindow else { throw PreviewError("Missing second window") }
        try require(target != initial, "Split did not select the new window")
        func current() -> SceneWindow? {
            scene.displays.flatMap(\.windows).first { $0.id == target }
        }
        let original = current()?.frame.width
        try click(.dispatch(.run(.resize(5))))
        try require(current()?.frame.width != original, "Resize had no effect")
        for (action, field) in [(DesktopAction.float, \SceneWindow.floating),
                                 (.solo, \SceneWindow.solo), (.fullscreen, \SceneWindow.fullscreen)] {
            try click(.dispatch(.run(action)))
            try require(current()?[keyPath: field] == true, "Failed to enter \(action)")
            try click(.dispatch(.run(action)))
            try require(current()?[keyPath: field] == false, "Failed to exit \(action)")
        }
        try click(.open(.send))
        try click(.dispatch(.run(.send(17))))
        try require(scene.selectedSlot == slot && current() == nil, "Send stole focus or failed")
        try click(.dispatch(.run(.select(17))))
        try require(current() != nil, "Destination missing sent window")
        try click(.dispatch(.run(.close)))
        try require(current() == nil, "Close left the same window in view")
        try click(.dispatch(.run(.secondary)))
        try require(scene.displays.count == 1 && scene.selectedSlot == slot, "Detach changed the surviving laptop slot")
        try click(.dispatch(.run(.switchBank)))
        try require(scene.selectedSlot == 17, "Folded bank switch failed")
        try click(.dispatch(.run(.secondary)))
        try require(scene.displays.count == 2, "Reattachment failed")
    }

    private func delegation() throws {
        canvas.draw(view)
        let slot = scene.selectedSlot
        try click(.dispatch(.run(.allocate)))
        try require(scene.lease.active && scene.displays.contains(where: \.agent), "Missing allocation")
        try click(.open(.agent))
        try click(.dispatch(.run(.agentArrange)))
        try click(.open(.agent))
        try click(.dispatch(.run(.agentFocus)))
        try require(scene.selectedSlot == slot && scene.events.first?.status == .refused, "Foreground escaped scope")
        try click(.dispatch(.run(.revoke)))
        try require(!scene.lease.active && scene.lease.widget == nil, "Revoke left a live widget")
        try click(.open(.history))
        guard let latest = scene.events.first else { throw PreviewError("Missing activity") }
        try click(.open(.receipt(latest)))
        try require(view.panel == .receipt(latest), "Receipt detail lost identity")
        try press(.escape)
        try click(.dispatch(.run(.allocate)))
        try press(.commands)
        try press(.text("fault"))
        try press(.enter)
        try click(.dispatch(.run(.secondary)))
        try require(!scene.lease.active && scene.lease.cleanupPending && scene.displays.count == 2
                    && scene.displays[1].windows.isEmpty, "Failed display teardown appeared complete")
        try invariant()
        try click(.dispatch(.run(.recover)))
        try require(!scene.lease.cleanupPending && !scene.displays[1].agent, "Visible recovery failed")
    }

    private func deviceChange() throws {
        view.send(.scenario(.recovery))
        for _ in 1...44 { view.send(.next) }
        canvas.draw(view)
        try click(.open(.telemetry))
        let command = Action.dispatch(.run(.volume(2)))
        for tick in [45, 75] {
            let point = try center(command)
            let generation = scene.outputGeneration
            view.mouseDown(point)
            for _ in scene.tick..<tick { view.send(.next) }
            canvas.draw(view)
            let now = scene
            view.mouseUp(point)
            try require(view.panel == .telemetry && scene == now && generation != scene.outputGeneration,
                        "A held control reached a replacement audio device")
            try invariant()
        }
        try click(command)
        try require(scene.metrics.first { $0.module == .volume }?.value == "44%", "Speakers did not resume")
    }

    private func incremental() throws {
        let full = try Bitmap(width: Int(canvas.size.width), height: Int(canvas.size.height),
                              scale: canvas.context.width / Int(canvas.size.width))
        guard let pixels = canvas.context.data, let reference = full.context.data else {
            throw PreviewError("Missing offscreen pixels")
        }
        for scenario in Scenario.allCases {
            var partial = 0
            view.send(.scenario(scenario))
            view.send(.playPause)
            canvas.draw(view)
            for _ in 1...120 {
                let damage = view.advancePlayback(in: canvas.size)
                if damage != nil { partial += 1 }
                canvas.draw(view, damage: damage)
                let targets = view.targets
                full.draw(view)
                try require(memcmp(pixels, reference, canvas.context.bytesPerRow * canvas.context.height) == 0,
                            "Incremental frame diverged from full repaint")
                try require(targets == view.targets, "Partial redraw changed hit regions")
            }
            try require(partial >= 90, "No sustained incremental redraws")
        }
        // Manual owner typing can interleave with an active or expiring lease.
        // Check all newlines, scroll boundaries and the end of the fixed draft.
        view.send(.scenario(.revocation))
        view.send(.playPause)
        canvas.draw(view)
        for i in 1...132 {
            if i.isMultiple(of: 3) { canvas.draw(view, damage: view.advancePlayback(in: canvas.size)) }
            canvas.draw(view, damage: view.advanceInput(in: canvas.size))
            let targets = view.targets
            full.draw(view)
            try require(memcmp(pixels, reference, canvas.context.bytesPerRow * canvas.context.height) == 0,
                        "Local input diverged from full repaint at ordinal \(i)")
            try require(targets == view.targets, "Local input changed hit regions")
        }
        try require(scene.tick == 44 && scene.inputs.delivered == 176 && !scene.lease.active,
                    "Interleaved input interrupted the receiver or changed the clock")
    }

    private func playback() throws {
        canvas.draw(view)
        try click(.open(.scenarios))
        try click(.dispatch(.scenario(.revocation)))
        try require(scene.paused && scene.tick == 0, "Playback did not reset")
        for replacement in [DesktopCommand.reset, .replay, .scenario(.revocation)] {
            let held = try center(.dispatch(.run(.revoke)))
            view.mouseDown(held)
            view.send(replacement)
            canvas.draw(view)
            let fresh = scene
            view.mouseUp(held)
            try require(scene.lease.active && scene == fresh, "Held revoke crossed a new session at the same generation")
        }
        let old = try center(.dispatch(.run(.revoke)))
        view.mouseDown(old)
        try require(view.key(.commands), "Cannot open palette")
        view.mouseUp(old) // before the next repaint
        try require(view.panel == .palette && scene.lease.active, "Control escaped behind a modal")
        try press(.escape)
        try press(.play)
        view.send(.tick)
        try press(.play)
        try require(scene.tick == 1 && scene.paused, "Play and pause mismatch")
        try click(.dispatch(.next))
        try require(scene.tick == 2 && scene.paused, "Step mismatch")
        try click(.dispatch(.replay))
        try require(scene.tick == 0 && view.needsClock, "Replay did not restart")
        let seed = scene
        view.setVisibility(false)
        canvas.context.clear(CGRect(origin: .zero, size: canvas.size))
        for _ in 0..<8 { view.send(.tick); canvas.draw(view) }
        try require(!view.needsClock && scene == seed && view.targets.isEmpty, "Hidden preview advanced")
        guard let pixels = canvas.context.data else { throw PreviewError("Missing offscreen pixels") }
        let image = Data(bytes: pixels, count: canvas.context.bytesPerRow * canvas.context.height)
        try require(image.allSatisfy { $0 == 0 }, "Hidden surface drew pixels")
        view.setVisibility(true)
        try require(view.needsClock, "Visible playback was not resumed")
        for _ in 1...25 { view.send(.tick) }
        canvas.draw(view)
        try require(scene.lease.active && scene.lease.widget != nil, "Missing private widget")
        let point = try center(.dispatch(.run(.revoke)))
        view.mouseDown(point)
        view.send(.tick)
        canvas.draw(view)
        let fenced = scene
        view.mouseUp(point)
        try require(!scene.lease.active && scene.lease.widget == nil && scene == fenced, "Stale click reached a new lease")
        for _ in 27...40 { view.send(.tick) }
        canvas.draw(view)
        try require(scene.displays.count == 1 && !scene.lease.active, "Lost allocation reappeared on laptop")
        try require(scene.metrics.contains { $0.module == .gpu && $0.freshness == .stale }, "Stale GPU status lost")
        for _ in 41...60 { view.send(.tick) }
        canvas.draw(view)
        try require(scene.metrics.contains { $0.module == .gpu && $0.freshness == .unknown }, "Unknown GPU status lost")
        try require(scene.displays.count == 2 && !scene.lease.active && scene.lease.widget == nil, "Grant reappeared")
        try click(.dispatch(.reset))
        try require(scene.paused && scene.tick == 0, "Reset mismatch")
    }
}
