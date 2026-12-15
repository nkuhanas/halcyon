import CoreGraphics
import Foundation
import OfflineDesktop

enum Panel: Equatable {
    case scenarios, telemetry, split, send, agent, history, tree(UInt64)
    case palette, receipt(SceneEvent)
}

enum Action: Equatable {
    case dispatch(DesktopCommand)
    case open(Panel)
    case dismiss, inert
    case paletteMode(chords: Bool)
    case page(Int)
}

struct Control: Equatable {
    let action: Action
    let frame: CGRect
    let label: String
}

struct PaletteItem {
    let title, detail, key: String
    let command: DesktopCommand
    let warning: String?

    static func list(in scene: DesktopScene, search: String, chords: Bool) -> [Self] {
        let items: [Self]
        if chords {
            items = scene.chords.map {
                Self(title: $0.label, detail: "Rule \($0.position)  ·  \($0.action)", key: $0.transport,
                     command: .chord($0.position), warning: $0.warning)
            }
        } else {
            items = scene.actions.map {
                Self(title: $0.title, detail: $0.id, key: $0.chord, command: .invoke($0.id),
                     warning: $0.enabled ? nil : $0.reason ?? "Unavailable in the simulator")
            }
        }
        guard !search.isEmpty else { return items }
        return items.filter { item in
            [item.title, item.detail, item.key, item.warning ?? ""].contains {
                $0.localizedCaseInsensitiveContains(search)
            }
        }
    }
}

// The only state here is transient presentation state. Every desktop change,
// including requests issued by the offscreen driver, goes through DesktopSession.
final class Preview {
    private var desktop: DesktopSession
    private(set) var scene: DesktopScene
    private(set) var targets: [Control] = []
    private var leaseLabels: [CGRect] = []
    private(set) var panel: Panel?
    private(set) var chords = false
    private(set) var query = ""
    private(set) var row = 0
    private(set) var keyboard: Control?
    private(set) var pointer: CGPoint?
    private(set) var pressed: Control?
    private(set) var hud: String?
    private(set) var visible = true
    var needsClock: Bool { visible && !scene.paused }
    private struct HitContext: Equatable {
        let window: UInt64?
        let slot: Int
        let lease: UInt64
        let active: Bool
        let displays: [UInt64]

        init(_ scene: DesktopScene) {
            window = scene.selectedWindow
            slot = scene.selectedSlot
            lease = scene.lease.generation
            active = scene.lease.active
            displays = scene.displays.map(\.generation)
        }
    }
    private var downOn: HitContext?
    let type = TypeCache()
    static let pageSize = 8
    static let minimum = CGSize(width: 1040, height: 660)

    init() {
        let session = DesktopSession()
        desktop = session
        scene = session.scene
    }

    var items: [PaletteItem] { PaletteItem.list(in: scene, search: query, chords: chords) }

    func setVisibility(_ visible: Bool) {
        self.visible = visible
        if !visible {
            invalidateInput()
            clearHUD()
        }
    }

    func draw(_ context: CGContext, size: CGSize, railsOnly: Bool = false, needsDraw: ((CGRect) -> Bool)? = nil) {
        guard visible else { return }
        let canvas = Canvas(context: context, type: type, needsDraw: needsDraw)
        let surface = Surface(view: self, canvas: canvas, size: size)
        if railsOnly { surface.drawRails(); return }
        surface.draw()
        targets = surface.controls
        leaseLabels = surface.leaseLabels
        if let keyboard, targets.contains(keyboard) {
            surface.c.outline(keyboard.frame, .blue, 7, 2)
        }
    }

    func find(_ point: CGPoint) -> Control? { targets.last { $0.frame.contains(point) } }

    // The host also calls this when replacing the content geometry, before the next paint.
    func invalidateInput() {
        targets = []
        leaseLabels = []
        cancelPress()
        keyboard = nil
    }

    private func perform(_ input: Action) {
        let previousPanel = panel
        keyboard = nil
        switch input {
        case .dispatch(let command):
            panel = nil
            send(command)
        case .open(let sheet):
            panel = sheet
            hud = nil
            query = ""
            chords = false
            row = 0
        case .inert:
            return
        case .dismiss:
            panel = nil
            query = ""
        case .paletteMode(let enabled):
            chords = enabled
            row = 0
            query = ""
            invalidateInput()
        case .page(let offset):
            changeRow(offset * Self.pageSize)
        }
        // AppKit may deliver another input before the replacement panel paints.
        if previousPanel != panel { invalidateInput() }
    }

    func send(_ command: DesktopCommand) {
        if command == .tick && !needsClock { return }
        let replacement = switch command {
        case .scenario, .reset, .replay: true
        case .playPause: scene.tick == scene.length
        default: false
        }
        let lease = scene.lease
        let context = HitContext(scene)
        let output = scene.outputGeneration
        desktop.send(command)
        scene = desktop.scene
        if replacement {
            // Replays intentionally reuse seed identities, including the lease.
            panel = nil
            query = ""
            row = 0
            chords = false
        }
        if replacement || lease.active != scene.lease.active || lease.generation != scene.lease.generation
            || (lease.widget != nil && scene.lease.widget == nil)
        {
            // Drop shaped private text and retired hit targets at the same boundary.
            type.invalidate()
            invalidateInput()
        } else if context != HitContext(scene) {
            invalidateInput()
        } else if output != scene.outputGeneration, panel == .telemetry || panel == .palette {
            // A volume button held through a default-device change must be
            // pressed again against the new output, even if its label matches.
            invalidateInput()
        }
        if command != .tick || scene.hud != nil {
            hud = panel == nil ? scene.hud : nil
        }
        if case .tree(let id) = panel, !scene.displays.contains(where: { $0.generation == id }) {
            panel = nil
        }
        // Rows in an open history or capability palette can disappear on the next tick.
        changeRow(0)
    }

    // On steady playback turns use the previous layout's value regions.
    // Grant transitions, new activity and overlays require a complete redraw,
    // including removal of private content.
    func advancePlayback(in size: CGSize) -> [CGRect]? {
        let before = scene, message = hud
        send(.tick)
        guard visible, panel == nil, pressed == nil, !targets.isEmpty, !scene.paused, message == hud,
            before.lease.generation == scene.lease.generation, before.lease.active == scene.lease.active,
            before.lease.summary == scene.lease.summary,
            before.events == scene.events, before.slots == scene.slots,
            before.displays.count == scene.displays.count, before.selectedWindow == scene.selectedWindow
        else { return nil }
        var dirty = [CGRect(0, 0, size.width, 64), CGRect(0, size.height - 42, size.width, 42)]
        if scene.lease.active {
            guard !leaseLabels.isEmpty else { return nil }
            dirty.append(contentsOf: leaseLabels)
        }
        if before.metrics != scene.metrics { dirty.append(CGRect(0, 108, size.width, Surface.railHeight)) }
        for (old, current) in zip(before.displays, scene.displays) where old != current {
            guard old.generation == current.generation, old.workspace == current.workspace, old.tree == current.tree,
                old.windows.count == current.windows.count else { return nil }
            for (previous, win) in zip(old.windows, current.windows) where previous != win {
                guard win.id == previous.id, win.app == .editor, win.frame == previous.frame,
                    let button = targets.first(where: { $0.action == .dispatch(.run(.pick(win.id))) })
                else { return nil }
                // Only the inner text and status change. Keep clipping
                // inside the tile, away from neighboring antialiased edges.
                let box = button.frame
                guard box.width >= 95, box.height > 48 else { return nil }
                dirty.append(CGRect(box.minX + 8, box.minY + 31, box.width - 16, box.height - 34).integral)
            }
        }
        return dirty
    }

    func clearHUD() { hud = nil }

    @discardableResult
    func hover(_ point: CGPoint?) -> Bool {
        let prior = pointer.flatMap(find)
        pointer = point
        let changed = prior != point.flatMap(find)
        if changed { keyboard = nil }
        return changed
    }

    func mouseDown(_ point: CGPoint) {
        hover(point)
        keyboard = nil
        pressed = find(point)
        downOn = pressed == nil ? nil : HitContext(scene)
    }

    func mouseUp(_ point: CGPoint) {
        hover(point)
        defer { pressed = nil; downOn = nil }
        guard let start = pressed, find(point) == start, downOn == HitContext(scene) else { return }
        perform(start.action)
    }

    func cancelPress() {
        pressed = nil
        downOn = nil
        pointer = nil
    }

    private func changeRow(_ amount: Int) {
        guard panel == .palette || panel == .history else { return }
        let count = panel == .history ? scene.events.count : items.count
        let next = max(0, min(count - 1, row + amount))
        if row != next { invalidateInput() }
        row = next
    }

    func scroll(_ amount: Int) {
        guard panel == .palette || panel == .history else { return }
        changeRow(amount)
        keyboard = nil
        pointer = nil
    }

    enum Key { case tab, previous, escape, enter, up, down, backspace, commands, play, step, text(String) }

    // Return false when AppKit should keep handling the key.
    @discardableResult
    func key(_ key: Key) -> Bool {
        switch key {
        case .escape:
            if panel == nil, keyboard == nil { return false }
            perform(.dismiss)
        case .commands:
            perform(panel == .palette ? .dismiss : .open(.palette))
        case .tab, .previous:
            let choices = targets.filter { $0.action != .dismiss && $0.action != .inert }.sorted {
                ($0.frame.midY, $0.frame.midX) < ($1.frame.midY, $1.frame.midX)
            }
            guard !choices.isEmpty else { return false }
            let forward = if case .tab = key { true } else { false }
            let index = choices.firstIndex { $0 == keyboard } ?? (forward ? -1 : choices.count)
            let delta = forward ? 1 : -1
            keyboard = choices[(index + delta + choices.count) % choices.count]
            pointer = nil
        case .enter:
            if let keyboard, targets.contains(keyboard) {
                perform(keyboard.action)
            } else if panel == .palette {
                let commands = items
                if commands.indices.contains(row), commands[row].warning == nil {
                    perform(.dispatch(commands[row].command))
                }
            } else if panel == .history, scene.events.indices.contains(row) {
                perform(.open(.receipt(scene.events[row])))
            } else { return false }
        case .up, .down:
            guard panel == .palette || panel == .history else { return false }
            let delta = if case .up = key { -1 } else { 1 }
            scroll(delta)
        case .text(let value):
            guard panel == .palette else { return false }
            query += value.filter { !$0.isNewline }.prefix(max(0, 64 - query.count))
            row = 0
            invalidateInput()
        case .backspace:
            guard panel == .palette else { return false }
            if !query.isEmpty { query.removeLast() }
            row = 0
            invalidateInput()
        case .play, .step:
            guard panel == nil else { return false }
            let command: DesktopCommand = if case .play = key { .playPause } else { .next }
            perform(.dispatch(command))
        }
        return true
    }
}
