import CoreGraphics
import DesktopCore
import Foundation
import HalcyonAppearance
import OfflineDesktop
import ShadowPlanning
import WindowInventory

package enum Panel: Equatable {
    case scenarios, telemetry, split, send, agent, history, tree(UInt64)
    case palette, receipt(SceneEvent)
    case source, inventory, observedWindow(WindowID), readings, proposal, move
}

package enum Action: Equatable {
    case dispatch(DesktopCommand)
    case open(Panel)
    case dismiss, inert
    case paletteMode(chords: Bool)
    case page(Int)
    case mode(ShadowSource?), plan(ShadowAction), refresh, candidates, inventoryPage(Int), framesPage(Int)
}

package struct Control: Equatable {
    package let action: Action
    package let frame: CGRect
    package let label: String
}

package struct PaletteItem {
    let title, detail, key: String
    let command: DesktopCommand
    package let warning: String?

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
package final class Preview {
    private var desktop: DesktopSession
    package private(set) var scene: DesktopScene
    package private(set) var targets: [Control] = []
    private var leaseLabels: [CGRect] = []
    private var clockLabel: CGRect?
    private var draftDamage: [CGRect]?
    package private(set) var panel: Panel? {
        didSet {
            guard panel != oldValue else { return }
            inspection = panel == .agent ? desktop.inspectAgent() : nil
        }
    }
    package private(set) var inspection: AgentInspection?
    private(set) var chords = false
    private(set) var query = ""
    package private(set) var row = 0
    package private(set) var keyboard: Control?
    private(set) var pointer: CGPoint?
    package private(set) var pressed: Control?
    private(set) var hud: String?
    private(set) var visible = true
    package var needsClock: Bool { visible && shadow == nil && !scene.paused }
    let supportsShadow: Bool
    var usesRailSubviews = false

    func rails(in size: CGSize) -> [Rail] {
        let layout = Workbench(size: size)
        if let shadow { return [Rail(shadow: shadow, frame: layout.nativeRail)] }
        return scene.displays.enumerated().map {
            Rail(display: $1, frame: layout.screen($0), scene: scene)
        }
    }
    package private(set) var shadow: ShadowModel?
    package private(set) var needsRestart = false

    // Any native sample belongs exclusively to this temporary shadow ledger.
    // No reference to the owner or agent simulator crosses the boundary.
    @discardableResult
    package func receive(_ value: DesktopObservation) -> Bool {
        guard visible, !needsRestart, let shadow, shadow.source == .native else { return false }
        if value.inventory.issues.contains(.sleeping) || value.inventory.issues.contains(.inactive) {
            changeMode(.native)
            needsRestart = true
            return true
        }
        guard shadow.receive(value) else { return false }
        invalidateInput()
        type.invalidate()
        if case .observedWindow(let id) = panel, shadow.window(id) == nil { panel = nil }
        changeRow(0)
        return true
    }

    @discardableResult
    package func age(to time: Tick) -> Bool {
        guard let shadow, shadow.age(to: time) else { return false }
        invalidateInput()
        return true
    }

    private func changeMode(_ source: ShadowSource?) {
        guard supportsShadow else { return }
        if shadow == nil, !scene.paused { send(.playPause) }
        panel = nil
        row = 0
        hud = nil
        query = ""
        chords = false
        type.invalidate()
        invalidateInput()
        shadow = source.map(ShadowModel.init)
        needsRestart = false
    }
    private struct HitContext: Equatable {
        let window: UInt64?
        let slot: Int
        let lease: UInt64
        let active: Bool
        let heldIssue: UInt64?
        let needsRecovery: Bool
        let canAllocate: Bool
        let displays: [UInt64]

        init(_ scene: DesktopScene) {
            window = scene.selectedWindow
            slot = scene.selectedSlot
            lease = scene.lease.generation
            active = scene.lease.active
            heldIssue = scene.lease.heldIssue
            needsRecovery = scene.lease.needsRecovery
            canAllocate = scene.lease.canAllocate
            displays = scene.displays.map(\.generation)
        }
    }
    private var downOn: HitContext?
    var palette: PreviewPalette?
    package static var themes: [String] { DesktopTheme.allCases.map(\.rawValue) }
    package func setTheme(_ identifier: String) {
        guard let theme = DesktopTheme(rawValue: identifier) else { return }
        palette = PreviewPalette(theme)
    }
    package let type = TypeCache()
    package static let pageSize = 8
    package static let minimum = CGSize(width: 1040, height: 660)

    package init(supportsShadow: Bool = false) {
        self.supportsShadow = supportsShadow
        let session = DesktopSession()
        desktop = session
        scene = session.scene
    }

    package var items: [PaletteItem] { PaletteItem.list(in: scene, search: query, chords: chords) }

    package func setVisibility(_ visible: Bool) {
        self.visible = visible
        if !visible {
            invalidateInput()
            clearHUD()
            if shadow?.source == .native {
                changeMode(.native)
                needsRestart = true
            }
        }
    }

    package func draw(_ context: CGContext, size: CGSize, railsOnly: Bool = false, needsDraw: ((CGRect) -> Bool)? = nil) {
        guard visible else { return }
        let canvas = Canvas(context: context, type: type, palette: palette, needsDraw: needsDraw)
        let surface = Surface(view: self, canvas: canvas, size: size)
        if railsOnly { surface.drawRails(); return }
        surface.draw()
        targets = surface.controls
        leaseLabels = surface.leaseLabels
        clockLabel = surface.clockLabel
        draftDamage = surface.draftDamage
        if let keyboard, targets.contains(keyboard) {
            surface.c.outline(keyboard.frame, .blue, 7, 2)
        }
    }

    package func find(_ point: CGPoint) -> Control? { targets.last { $0.frame.contains(point) } }

    // The host also calls this when replacing the content geometry, before the next paint.
    package func invalidateInput() {
        targets = []
        leaseLabels = []
        clockLabel = nil
        draftDamage = nil
        cancelPress()
        keyboard = nil
    }

    private func perform(_ input: Action) {
        let previousPanel = panel
        keyboard = nil
        switch input {
        case .mode(let source):
            changeMode(source)
        case .plan(let action):
            guard let shadow else { return }
            panel = nil
            shadow.send(action)
            invalidateInput()
        case .refresh:
            guard let shadow else { return }
            needsRestart = false
            shadow.reload()
            invalidateInput()
        case .candidates:
            shadow?.toggleCandidates()
            invalidateInput()
        case .inventoryPage(let delta):
            shadow?.changePage(by: delta, frames: false)
            invalidateInput()
        case .framesPage(let delta):
            shadow?.changePage(by: delta, frames: true)
            invalidateInput()
        case .dispatch(let command):
            guard shadow == nil else { return }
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
        if previousPanel != panel {
            if previousPanel == .palette {
                query = ""
                type.invalidate()
            }
            invalidateInput()
        }
    }

    package func send(_ command: DesktopCommand) {
        guard shadow == nil, command != .tick || needsClock else { return }
        let replacement = switch command {
        case .scenario, .reset, .replay: true
        case .playPause: scene.tick == scene.length
        default: false
        }
        let lease = scene.lease
        let context = HitContext(scene)
        let output = scene.outputGeneration
        desktop.send(command)
        if panel == .agent && !replacement { inspection = desktop.inspectAgent() }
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

    // Preserve full repaint on an authority, input context or display change.
    // Otherwise request only the value regions which could have changed.
    package func advancePlayback(in size: CGSize) -> [CGRect]? {
        let before = scene
        send(.tick)
        return damage(from: before, in: size)
    }

    package func advanceInput(in size: CGSize) -> [CGRect]? {
        let before = scene, focused = keyboard
        guard key(.input), focused == nil else { return nil }
        return damage(from: before, in: size)
    }

    private func damage(from before: DesktopScene, in size: CGSize) -> [CGRect]? {
        guard visible, panel == nil, pressed == nil, !targets.isEmpty, let clockLabel,
            before.paused == scene.paused, before.lease.generation == scene.lease.generation,
            before.lease.active == scene.lease.active, before.slots == scene.slots,
            before.lease.cleanupPending == scene.lease.cleanupPending,
            before.lease.canAllocate == scene.lease.canAllocate,
            before.displays.count == scene.displays.count, before.selectedWindow == scene.selectedWindow
        else { return nil }
        let layout = Workbench(size: size)
        var dirty = [CGRect(0, size.height - 42, size.width, 42)]
        if before.tick != scene.tick { dirty.append(clockLabel) }
        if before.lease.summary != scene.lease.summary || before.events != scene.events ||
            before.lease.outstanding != scene.lease.outstanding || before.lease.quarantined != scene.lease.quarantined {
            let top = layout.screen(0).maxY + 59
            dirty.append(CGRect(0, top, size.width, size.height - 42 - top))
        }
        if before.metrics != scene.metrics { dirty.append(CGRect(0, 108, size.width, Surface.railHeight)) }
        for (index, old) in before.displays.enumerated() {
            let current = scene.displays[index]
            guard current.generation == old.generation, current.workspace == old.workspace,
                current.agent == old.agent else { return nil }
            let changedSummary = current.agent && before.lease.summary != scene.lease.summary
            if changedSummary || old.tree != current.tree || old.windows.count != current.windows.count {
                dirty.append(layout.screen(index).insetBy(dx: -1, dy: -1))
                continue
            }
            for (previous, win) in zip(old.windows, current.windows) where previous != win {
                guard win.id == previous.id, win.app == .editor, win.frame == previous.frame,
                    let button = targets.first(where: { $0.action == .dispatch(.run(.pick(win.id))) }),
                    let changed = Surface.editorDamage(in: button.frame, old: previous.inputs, new: win.inputs)
                else { return nil }
                dirty.append(changed)
            }
        }
        if scene.lease.active && before.tick != scene.tick {
            guard !leaseLabels.isEmpty else { return nil }
            for label in leaseLabels where !dirty.contains(where: { $0.contains(label) }) { dirty.append(label) }
        }
        return dirty
    }

    func clearHUD() { hud = nil }

    @discardableResult
    package func hover(_ point: CGPoint?) -> Bool {
        let prior = pointer.flatMap(find)
        pointer = point
        let changed = prior != point.flatMap(find)
        if changed { keyboard = nil }
        return changed
    }

    // A nil damage list means full repaint. In particular, a source
    // invalidation or resize discards both the press and its dirty regions.
    @discardableResult
    package func mouseDown(_ point: CGPoint) -> [CGRect]? {
        let previous = pointer.flatMap(find)
        let focus = keyboard
        hover(point)
        keyboard = nil
        pressed = find(point)
        downOn = pressed == nil ? nil : HitContext(scene)
        guard panel == nil, let pressed, case .plan(.resize) = pressed.action,
              let footer = draftDamage?.last, previous == nil || previous == pressed, focus == nil
        else { return nil }
        return [pressed.frame.insetBy(dx: -3, dy: -3), footer]
    }

    @discardableResult
    package func mouseUp(_ point: CGPoint) -> [CGRect]? {
        hover(point)
        defer { pressed = nil; downOn = nil }
        guard let start = pressed, find(point) == start, downOn == HitContext(scene) else { return nil }
        let affected = draftDamage
        let previous = shadow?.scene.phase
        perform(start.action)
        guard case .plan(.resize) = start.action, previous == .proposed, shadow?.scene.phase == .proposed
        else { return nil }
        return affected?.map { $0.insetBy(dx: -3, dy: -3).integral }
    }

    func cancelPress() {
        pressed = nil
        downOn = nil
        pointer = nil
    }

    private func changeRow(_ amount: Int) {
        if panel == .inventory {
            let count = shadow?.scene.snapshot?.displays.count ?? 0
            let next = max(0, min(max(0, count - 1) / Self.pageSize, row + amount.signum()))
            if row != next { invalidateInput() }
            row = next
            return
        }
        guard panel == .palette || panel == .history else { return }
        let count = panel == .history ? scene.events.count : items.count
        let next = max(0, min(count - 1, row + amount))
        if row != next { invalidateInput() }
        row = next
    }

    var scrollable: Bool {
        panel == .palette || panel == .history || panel == .inventory || (panel == nil && shadow != nil)
    }

    package func scroll(_ amount: Int) {
        guard scrollable else { return }
        if shadow != nil && panel == nil { perform(.inventoryPage(amount.signum())) }
        changeRow(amount)
        keyboard = nil
        pointer = nil
    }

    package enum Key { case tab, previous, escape, enter, up, down, backspace, commands, play, step, input, text(String) }

    // Return false when AppKit should keep handling the key.
    @discardableResult
    package func key(_ key: Key) -> Bool {
        switch key {
        case .escape:
            if panel == nil, keyboard == nil { return false }
            perform(.dismiss)
        case .commands:
            guard shadow == nil else { return false }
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
            guard scrollable else { return false }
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
        case .input:
            guard panel == nil, shadow == nil else { return false }
            perform(.dispatch(.ownerInput))
        case .play, .step:
            guard panel == nil, shadow == nil else { return false }
            let command: DesktopCommand = if case .play = key { .playPause } else { .next }
            perform(.dispatch(command))
        }
        return true
    }
}
