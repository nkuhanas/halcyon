import CoreGraphics
import OfflineDesktop

extension EventStatus {
    var ink: Ink {
        switch self {
        case .verified: .mint
        case .refused: .coral
        case .cancelled: .dim
        case .unknown: .amber
        case .pending: .violet
        case .info: .blue
        }
    }
}

extension SceneDisplay {
    var standby: Bool { !agent && slot == nil }
    var accent: Ink { agent ? .amber : standby ? .dim : .blue }
}

// AppKit subviews and the offscreen surface use the same geometry even
// between a host resize and the first redraw at the new size.
struct Workbench {
    let size: CGSize
    var compact: Bool { size.width < 1200 }
    var pad: CGFloat { compact ? 18 : 24 }
    var spacing: CGFloat { compact ? 14 : 18 }
    var nativeRail: CGRect { CGRect(pad, 76, size.width - pad * 2, Rail.height) }

    func screen(_ index: Int) -> CGRect {
        let inspector = min(244, max(170, floor(size.height * 0.25)))
        let width = floor((size.width - pad * 2 - spacing) / 2)
        let height = min(floor(width * 0.78), max(226, size.height - inspector - 220))
        return CGRect(pad + CGFloat(index) * (width + spacing), 108, width, height)
    }
}

// Layout, drawing and hit testing share a single pass. The renderer has no way
// to issue a command. It publishes the exact targets presented in that pass.
package final class Surface {
    let view: Preview
    package let c: Canvas
    let scene: DesktopScene
    let bounds: CGRect
    var controls: [Control] = []
    // Playback invalidates only the value regions published by this layout.
    var leaseLabels: [CGRect] = []
    var clockLabel: CGRect?
    var draftDamage: [CGRect]?
    var layout: Workbench { Workbench(size: bounds.size) }
    var compact: Bool { layout.compact }
    var pad: CGFloat { layout.pad }
    var spacing: CGFloat { layout.spacing }

    package init(view: Preview, canvas: Canvas, size: CGSize) {
        self.view = view
        self.c = canvas
        self.scene = view.scene
        self.bounds = CGRect(origin: .zero, size: size)
        controls.reserveCapacity(80)
    }

    var monitor: CGRect { layout.screen(0) }
    package func screenBox(_ offset: Int) -> CGRect { layout.screen(offset) }

    func draw() {
        c.fill(bounds, .base)
        if let shadow = view.shadow {
            shadowDesk(shadow)
            if let panel = view.panel {
                controls.removeAll(keepingCapacity: true)
                show(panel)
            }
            return
        }
        header()
        for i in 0..<2 {
            let frame = screenBox(i)
            if scene.displays.indices.contains(i) {
                let display = scene.displays[i]
                caption(display, frame)
                screen(display, frame)
            } else {
                detached(frame)
            }
        }
        tools(monitor.maxY + 12)
        let start = monitor.maxY + 64
        inspectors(CGRect(pad, start, bounds.width - pad * 2, bounds.height - start - 44))
        status()
        if let panel = view.panel {
            controls.removeAll(keepingCapacity: true)
            show(panel)
        }
    }

    @discardableResult
    func bind(_ action: Action, _ frame: CGRect, _ label: String) -> Bool {
        guard !frame.isEmpty else { return false }
        let target = Control(action: action, frame: frame, label: label)
        controls.append(target)
        return view.keyboard == target || (view.pointer.map { frame.contains($0) } ?? false)
    }

    func button(
        _ frame: CGRect, _ action: Action, _ label: String = "", icon: Glyph? = nil, hint: String = "",
        tint: Ink = .note, primary: Bool = false, selected: Bool = false, chevron: Bool = false,
        flat: Bool = false
    ) {
        let hover = bind(action, frame, hint.isEmpty ? label : hint)
        guard c.paints(frame) else { return }
        let foreground: Ink = primary ? .onAction : (hover ? .text : tint)
        let background: Ink =
            if primary { hover ? Ink(0x557aff, role: .actionHover) : .blueAction }
            else if selected { tint.opacity(0.15) }
            else if hover { Ink.edge } else { .raised }
        if !flat || hover || selected {
            c.fill(frame, background, 7)
        }
        if view.keyboard?.action == action && view.keyboard?.frame == frame {
            c.outline(frame, .text, 7, 1.5)
        } else if selected {
            c.outline(frame, tint.opacity(0.4), 7)
        }
        let symbol: CGFloat = icon == nil ? 0 : 16
        let gap: CGFloat = label.isEmpty || icon == nil ? 0 : 6
        let arrow: CGFloat = chevron ? 18 : 0
        let text = min(max(0, frame.width - symbol - gap - arrow - 8), c.width(label, 13, .medium))
        let left = frame.minX + max(0, floor((frame.width - symbol - text - gap - arrow) / 2))
        if let icon { c.icon(icon, CGRect(left, frame.midY - 8, 16, 16), foreground) }
        c.text(label, CGRect(left + symbol + gap, frame.minY, text, frame.height), 13, foreground, .medium)
        if chevron { c.icon(.down, CGRect(left + symbol + gap + text + 5, frame.midY - 7, 14, 14), foreground) }
        if view.pressed?.action == action && view.pressed?.frame == frame { c.fill(frame, .white.opacity(0.13), 7) }
    }

    func tag(_ frame: CGRect, _ text: String, _ tint: Ink, size: CGFloat = 11) {
        c.fill(frame, tint.opacity(0.12), 5)
        c.text(text, frame.inset(3, 0), size, tint, .bold, .center)
    }

    func modeSelector() -> CGFloat {
        c.fill(CGRect(0, 0, bounds.width, 62), Ink(0x151720, role: .header))
        c.fill(CGRect(0, 61, bounds.width, 1), .edge)
        c.icon(.mark, CGRect(pad, 14, 35, 35))
        if !compact || !view.supportsShadow {
            c.text("Halcyon", CGRect(pad + 44, 0, 92, 62), 21, .text, .bold)
        }
        guard view.supportsShadow else {
            tag(CGRect(pad + 139, 20, 68, 22), "OFFLINE", .mint)
            return pad + 212
        }
        let offset: CGFloat = compact ? 45 : 144
        let area = CGRect(pad + offset, 13, 179, 36)
        let synthetic = view.shadow == nil
        c.fill(area, .base, 9)
        button(area.inset(2, 2).left(90), synthetic ? .inert : .mode(nil), "Simulator",
               hint: synthetic ? "Simulated windows and effects" : "Stop inspection and discard the hypothetical workspace",
               tint: synthetic ? .mint : .note, selected: synthetic, flat: true)
        button(area.inset(2, 2).right(83), .open(.source), "Shadow", hint: "Choose a local source for dry-run planning",
               tint: synthetic ? .note : .violet, selected: !synthetic, flat: true)
        return area.maxX
    }

    func header() {
        let brand = modeSelector()
        let end = bounds.maxX - pad
        let commands = CGRect(end - 143, 14, 143, 34)
        let external = scene.displays.count == 2
        let attach = CGRect(commands.minX - (compact ? 118 : 164), 14, compact ? 108 : 154, 34)
        button(attach, .dispatch(.run(.secondary)), compact ? (external ? "Detach" : "Attach")
               : (external ? "Detach display" : "Attach display"),
               icon: external ? .screen : .topology, hint: "Toggle the virtual external display")
        button(commands, .open(.palette), "Commands    ⌘K", icon: .search, hint: "Search actions or test a simulated chord")
        let width = min(compact ? 496 : 554, attach.minX - brand - 22)
        let left = brand + floor((attach.minX - brand - width) / 2)
        let scenario = CGRect(left, 14, 144, 34)
        button(scenario, .open(.scenarios), scene.scenario.rawValue, hint: "Choose a scenario", tint: .text, chevron: true)
        let playing = !scene.paused
        let play = CGRect(scenario.maxX + 10, 14, 84, 34)
        button(play, .dispatch(.playPause), playing ? "Pause" : "Play", icon: playing ? .pause : .play,
               hint: "Play or pause  ·  Space", primary: true)
        for (index, pair) in [(DesktopCommand.next, Glyph.next, "Advance one tick  ·  →"),
                              (.reset, .reset, "Reset the scenario and pause"),
                              (.replay, .replay, "Restart and play the scenario")].enumerated() {
            button(CGRect(play.maxX + 4 + CGFloat(index) * 35, 14, 34, 34),
                   .dispatch(pair.0), icon: pair.1, hint: pair.2, flat: true)
        }
        let clock = CGRect(play.maxX + 120, 14, width - 358, 34)
        clockLabel = clock.insetBy(dx: -2, dy: -2).integral
        let pct = min(1, CGFloat(scene.tick) / CGFloat(max(scene.length, 1)))
        c.text("Tick \(scene.tick) / \(scene.length)", clock.inset(0, 1).offsetBy(dx: 0, dy: -4), 12, .note, .mono)
        let track = CGRect(clock.minX, clock.maxY - 5, clock.width, 3)
        c.fill(track, .edge, 2)
        c.fill(track.left(track.width * pct), .blue, 2)
    }

    func caption(_ display: SceneDisplay, _ frame: CGRect) {
        let row = CGRect(frame.minX, frame.minY - 40, frame.width, 34)
        let text = display.name
        let width = min(row.width - 310, c.width(text, 15, .bold))
        c.icon(display.notch > 0 ? .laptop : .screen, row.left(20).center(19), .note)
        c.text(text, row.dropping(28).left(width), 15, .text, .bold)
        let tagBox = CGRect(row.minX + width + 40, row.midY - 10, display.standby ? 72 : 61, 20)
        tag(tagBox, display.agent ? "AGENT" : display.standby ? "STANDBY" : "OWNER", display.accent)
        let descriptor = "\(display.width / max(display.scale, 1)) × \(display.height / max(display.scale, 1))  ·  g\(display.generation)"
        let detail = row.dropping(width + tagBox.width + 53, trailing: 81)
        if let divergent = display.windows.first(where: { $0.divergentFrame != nil }) {
            c.text("W\(divergent.id) · readback differs", detail, 12, .amber, .medium, .right)
        } else {
            c.text(descriptor, detail, 11.5, .dim, .mono, .right)
        }
        button(row.right(72).inset(0, 3), .open(.tree(display.generation)), "Tree", icon: .tree,
               hint: "Inspect \(display.workspace), window geometry and generation", flat: true)
    }

    func detached(_ frame: CGRect) {
        let row = CGRect(frame.minX, frame.minY - 40, frame.width, 34)
        c.icon(.screen, row.left(20).center(19), .dim)
        c.text("External display", row.dropping(28), 15, .note, .bold)
        c.fill(frame, .panel, 13)
        c.outline(frame, .edge, 13)
        c.icon(.topology, CGRect(frame.midX - 20, frame.midY - 83, 40, 40), .dim)
        c.text("Display detached", frame.center(202).offsetBy(dx: 0, dy: -15), 17, .text, .bold, .center)
        c.text("Both workspace banks are on the laptop.",
               CGRect(frame.minX, frame.midY - 1, frame.width, 30), 13, .dim, .body, .center)
        button(CGRect(frame.midX - 84, frame.midY + 46, 168, 32),
               .dispatch(.run(.secondary)), "Attach display", icon: .topology, tint: .blue)
    }
}
