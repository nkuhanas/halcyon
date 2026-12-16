import CoreGraphics
import Foundation
import OfflineDesktop

extension Surface {
    func show(_ panel: Panel) {
        let size: CGSize
        let title: String
        switch panel {
        case .scenarios: (title, size) = ("Choose a scenario", CGSize(width: 610, height: 410))
        case .telemetry: (title, size) = ("Simulated providers", CGSize(width: 720, height: 536))
        case .split: (title, size) = ("Window placement", CGSize(width: 550, height: 278))
        case .agent: (title, size) = ("Agent allocation", CGSize(width: 646, height: 520))
        case .send: (title, size) = ("Send without following", CGSize(width: 580, height: 272))
        case .history: (title, size) = ("Activity and receipts", CGSize(width: 848, height: 454))
        case .tree: (title, size) = ("Workspace tree", CGSize(width: 654, height: 506))
        case .palette: (title, size) = ("Command palette", CGSize(width: 734, height: 568))
        case .receipt: (title, size) = ("Operation detail", CGSize(width: 576, height: 350))
        case .source: (title, size) = ("Choose a shadow source", CGSize(width: 632, height: 389))
        case .inventory:
            let count = min(Preview.pageSize, max(1, view.shadow?.scene.snapshot?.displays.count ?? 0))
            (title, size) = ("Displays and coverage", CGSize(width: 836, height: 308 + count * 34))
        case .observedWindow: (title, size) = ("Window evidence", CGSize(width: 624, height: 494))
        case .readings: (title, size) = ("Read-only providers", CGSize(width: 872, height: 530))
        case .proposal: (title, size) = ("Hypothetical workspace", CGSize(width: 680, height: 425))
        case .move: (title, size) = ("Move in the draft", CGSize(width: 544, height: 168))
        }
        bind(.dismiss, bounds, "Dismiss")
        c.fill(bounds, .shadow.opacity(0.66))
        let box = CGRect(floor(bounds.midX - size.width / 2), floor(bounds.midY - size.height / 2),
                         size.width, size.height)
        bind(.inert, box, "")
        c.fill(box, .panel, 16)
        c.outline(box, Ink(0x454A60, role: .edge), 16)
        let header = CGRect(box.minX + 22, box.minY + 10, box.width - 36, 36)
        c.text(title, header, 17, .text, .bold)
        button(header.right(34), .dismiss, icon: .close, hint: "Dismiss", flat: true)
        c.fill(CGRect(box.minX + 1, header.maxY + 8, box.width - 2, 1), .edge)
        let body = CGRect(box.minX + 21, box.minY + 68, box.width - 42, box.height - 83)
        switch panel {
        case .scenarios: chooseScenario(body)
        case .telemetry: metrics(body)
        case .split: placement(body)
        case .agent: agent(body)
        case .send: destinations(body)
        case .history: listing(body, palette: false)
        case .tree(let id): tree(body, id)
        case .palette: listing(body, palette: true)
        case .receipt(let event): receipt(body, event)
        default: inspectShadow(panel, body)
        }
    }

    private func chooseScenario(_ box: CGRect) {
        let tips: [Scenario: String] = [
            .sandbox: "Arrange windows, change banks and try the controls.",
            .revocation: "Run concurrent work, revoke access and cycle the display.",
            .success: "Watch the agent finish and release its resources.",
            .workflow: "Trace Yazi, a delayed Ghostty launch and a surviving tmux task.",
            .recovery: "Compare simulated effects and independent readback.",
        ]
        for (index, option) in Scenario.allCases.enumerated() {
            let item = CGRect(box.minX, box.minY + CGFloat(index) * 55, box.width, 52)
            let hover = bind(.dispatch(.scenario(option)), item, option.rawValue)
            let active = scene.scenario == option
            if hover || active { c.fill(item, active ? .blue.opacity(0.12) : .raised, 8) }
            if active { c.icon(.check, item.left(37).center(16), .blue) }
            c.text(option.rawValue, item.dropping(39).offsetBy(dx: 0, dy: -10), 14, active ? .blue : .text, .bold)
            c.text(tips[option] ?? "", item.dropping(39).offsetBy(dx: 0, dy: 10), 12.5, .note)
        }
        c.text("Selecting a scenario resets the simulation and pauses playback.",
               CGRect(box.minX, box.maxY - 32, box.width, 32), 12, .dim, .medium, .center)
    }

    private func metrics(_ box: CGRect) {
        for (index, item) in scene.metrics.prefix(11).enumerated() {
            let row = CGRect(box.minX, box.minY + CGFloat(index) * 33, box.width, 32)
            let tint: Ink = item.freshness == .current ? .mint : item.color
            c.text(item.module.label, row.left(99), 13, .text, .medium)
            c.text(item.reading, row.dropping(100).left(113), 12, item.color, .mono)
            tag(row.dropping(217).left(70).inset(0, 6), item.freshness.rawValue, tint)
            c.text(item.detail, row.dropping(300), 12.5, .note)
        }
        let row = CGRect(box.minX, box.maxY - 73, box.width, 34)
        button(row.left(133), .dispatch(.run(.volume(-2))), "Volume −2")
        button(row.dropping(142).left(133), .dispatch(.run(.volume(2))), "Volume +2")
        button(row.dropping(284).left(108), .dispatch(.run(.mute)), "Mute")
        button(row.right(198), .dispatch(.run(.sleep)), "Toggle sleep policy")
        c.text("Solid dot = occupied   ·   Ring = unknown   ·   Dash = stale   ·   Green outline = visible",
               CGRect(box.minX, box.maxY - 28, box.width, 28), 12, .dim, .medium, .center)
    }

    private func placement(_ box: CGRect) {
        for (row, title) in ["Split", "Focus", "Move"].enumerated() {
            let rect = CGRect(box.minX, box.minY + CGFloat(row) * 47, box.width, 36)
            c.text(title, rect.left(90), 13, .note, .medium)
            for (i, side) in Direction.allCases.enumerated() {
                let action: DesktopAction = switch row {
                case 0: .split(side)
                case 1: .focus(side)
                default: .move(side)
                }
                let cell = rect.dropping(94 + CGFloat(i) * 104).left(97)
                button(cell, .dispatch(.run(action)), side.rawValue.capitalized, hint: "\(title) \(side.rawValue)")
            }
        }
        c.text("Split adds a new window beside the selected leaf.",
               CGRect(box.minX, box.maxY - 39, box.width, 30), 13, .dim, .medium, .center)
    }

    private func destinations(_ box: CGRect) {
        for (i, slot) in scene.slots.prefix(20).enumerated() {
            let rect = CGRect(box.minX + CGFloat(i % 10) * 54, box.minY + CGFloat(i / 10) * 47, 48, 39)
            button(rect, .dispatch(.run(.send(slot.number))), String(slot.number), hint: "Send to \(slot.number)",
                   tint: slot.visible ? .mint : .note, selected: slot.focused)
        }
        let selected = scene.selectedWindow.map { "Window \($0)" } ?? "No window selected"
        c.text("\(selected)  ·  Current workspace \(scene.selectedSlot)",
               CGRect(box.minX, box.minY + 110, box.width, 30), 13, .text, .medium, .center)
        c.text("The destination receives the window. Owner attention stays here.",
               CGRect(box.minX, box.minY + 137, box.width, 30), 12.5, .dim, .medium, .center)
    }

    private func agent(_ box: CGRect) {
        let lease = scene.lease
        let title = CGRect(box.minX, box.minY, box.width, 30)
        let state = lease.active ? "Active until tick \(lease.expires)" :
            lease.cleanupPending ? "Grant fenced · cleanup pending" : lease.suspended ? "Suspended" : "No active grant"
        c.text(state, title, 15, lease.active ? .amber : .note, .bold)
        if lease.active { tag(title.right(116).inset(0, 4), "Generation \(lease.generation)", .amber) }
        c.text(lease.summary, CGRect(box.minX, box.minY + 30, box.width, 25), 13.5, .note)
        c.text("Global focus, keyboard, pointer, clipboard and capture stay with the owner.",
               CGRect(box.minX, box.minY + 63, box.width, 25), 13, .text, .medium)
        let metrics = CGRect(box.minX, box.minY + 102, box.width, 106)
        c.fill(metrics, .base, 9)
        let line = CGRect(metrics.minX + 14, metrics.minY + 6, metrics.width - 28, 30)
        if let inspection = view.inspection, lease.active {
            let state = inspection.reseeded ? "Reseeded after a gap" : "Agent view"
            c.text("\(state)  ·  sequence \(inspection.sequence)", line.left(299), 13, .note, .medium)
            c.text("Latest receipt  ·  \(inspection.latestStatus ?? "None")", line.right(268), 12.5, .text, .medium, .right)
            let entries = inspection.models.map { "W\($0.window)  r\($0.revision)" }.joined(separator: "     ")
            c.text("Published models     " + entries, line.offsetBy(dx: 0, dy: 31), 12.5, .blue, .mono)
            if let message = lease.widget {
                c.icon(.spark, line.left(18).center(15).offsetBy(dx: 0, dy: 62), .amber)
                c.text(message, line.dropping(24).offsetBy(dx: 0, dy: 62), 13, .amber, .medium)
            }
        } else {
            c.text("No scoped view available", line, 13, .note, .medium)
            c.text("Only an active grant can read its window models, receipts and private widget.",
                   line.offsetBy(dx: 0, dy: 31), 12.5, .dim)
        }
        c.text(lease.workload, CGRect(box.minX, box.minY + 219, box.width, 28), 13,
               lease.quarantined == 0 ? .note : .amber, .medium)
        let primary = CGRect(box.minX, box.maxY - 139, box.width, 36)
        let controls = primary.offsetBy(dx: 0, dy: 46)
        if lease.active && !lease.cleanupPending && lease.heldIssue != nil {
            let issued = lease.awaitingReadback
            let message = issued ? "Already issued. Cancelling or revoking now requires fresh readback."
                : "Still queued. Cancelling now prevents the resize from being issued."
            c.text(message, primary, 13, .note)
            if issued {
                button(controls.left(181), .dispatch(.run(.agentFinish)), "Finish layout",
                       hint: "Complete this issued layout with independent readback", tint: .blue)
            }
            button(controls.right(187), .dispatch(.run(.agentCancel)), "Cancel layout",
                   hint: "Cancel the current layout and retain any uncertainty", tint: .amber)
        } else if lease.active && !lease.cleanupPending && lease.quarantined == 0 {
            button(primary.left(181), .dispatch(.run(.agentArrange)), "Arrange", icon: .split,
                   hint: "Offer a new layout using this grant", tint: .blue)
            button(primary.dropping(193).left(212), .dispatch(.run(.agentEdit)), "Edit model",
                   hint: "Verify one revision in the agent editor", tint: .blue)
            button(primary.right(187), .dispatch(.run(.agentFocus)), "Request focus",
                   hint: "Attempt a forbidden foreground action")
            button(controls.left(181), .dispatch(.run(.agentDelay)), "Delay layout",
                   hint: "Issue a layout and hold it open for cancellation or revocation", tint: .amber)
            button(controls.dropping(193).left(212), .dispatch(.run(.agentFault)), "Partial layout",
                   hint: "Withhold readback after a partial sibling edit", tint: .amber)
        } else {
            let detail = lease.needsRecovery ? "Recover to check each hold against fresh evidence." :
                lease.allocationReason ?? "Allocate a fresh workspace to give the agent work."
            c.text(detail, controls, 13, .note)
        }
        let actions = CGRect(box.minX, box.maxY - 47, box.width, 36)
        if lease.needsRecovery {
            button(actions.left(168), .dispatch(.run(.recover)), "Recover", tint: .amber, selected: true)
        }
        if lease.active || lease.canAllocate {
            button(actions.right(187), .dispatch(.run(lease.active ? .revoke : .allocate)),
                   lease.active ? "Revoke" : "Allocate", tint: lease.active ? .coral : .amber, selected: true)
        }
    }

    private func tree(_ box: CGRect, _ id: UInt64) {
        guard let display = scene.displays.first(where: { $0.generation == id }) else { return }
        c.text("\(display.name)  ·  \(display.workspace)  ·  generation \(id)",
               CGRect(box.minX, box.minY, box.width, 25), 14, display.accent, .bold)
        let shape = CGRect(box.minX, box.minY + 30, box.width, 42)
        c.fill(shape, .base, 7)
        c.text(display.tree, shape.inset(10, 0), 12.5, .note, .mono)
        c.text("Display-local backing pixels  /  x, y, width, height",
               CGRect(box.minX, box.minY + 86, box.width, 26), 12, .dim, .medium)
        for (index, window) in display.windows.prefix(8).enumerated() {
            let line = CGRect(box.minX, box.minY + 118 + CGFloat(index) * 33, box.width, 32)
            let rect = window.frame
            c.text("\(window.id)   \(window.title)", line.left(312), 13, window.selected ? display.accent : .text, .medium)
            c.text("\(rect.x), \(rect.y)   \(rect.width) × \(rect.height)", line.right(290), 12, .note, .mono, .right)
        }
        if let item = display.windows.first(where: { $0.divergentFrame != nil }), let seen = item.divergentFrame {
            let actual = "Readback #\(item.id)   \(seen.x), \(seen.y)   \(seen.width) × \(seen.height)"
            c.text(actual, CGRect(box.minX, box.maxY - 30, box.width, 24), 12, .amber, .mono, .right)
        }
        let count = display.windows.count
        let total = count == 1 ? "1 visible window" : "\(count) visible windows"
        c.text(count > 8 ? "First 8 of " + total : total,
               CGRect(box.minX, box.maxY - 30, box.width, 24), 12, .dim, .medium)
    }

    private func receipt(_ box: CGRect, _ event: SceneEvent) {
        let title = CGRect(box.minX, box.minY, box.width, 30)
        tag(title.left(96).inset(0, 3), event.status.rawValue.capitalized, event.status.ink, size: 12.5)
        c.text("Tick \(event.tick)", title.dropping(108), 12, .dim, .mono)
        c.text(event.title, CGRect(box.minX, box.minY + 40, box.width, 30), 16, .text, .bold)
        c.paragraph(event.detail, CGRect(box.minX, box.minY + 80, box.width, 134), 13.5)
        button(CGRect(box.minX, box.maxY - 37, 136, 34), .open(.history), "All receipts", icon: .left)
    }

    private func listing(_ box: CGRect, palette: Bool) {
        let entries = palette ? view.items : []
        if palette {
            let tools = CGRect(box.minX, box.minY, box.width, 34)
            button(tools.left(120), .paletteMode(chords: false), "Actions", tint: .blue, selected: !view.chords)
            button(tools.dropping(128).left(162), .paletteMode(chords: true), "Simulated chords",
                   tint: .blue, selected: view.chords)
            let search = tools.dropping(306)
            c.fill(search, .base, 7)
            c.outline(search, .blue.opacity(0.7), 7)
            c.icon(.search, search.left(34).center(16), .dim)
            c.text(view.query.isEmpty ? "Type to filter" : view.query, search.dropping(36, trailing: 10), 13,
                   view.query.isEmpty ? .dim : .text)
        }
        let total = palette ? entries.count : scene.events.count
        let page = view.row / Preview.pageSize
        let first = page * Preview.pageSize
        let last = min(total, first + Preview.pageSize)
        let start = box.minY + (palette ? 49 : 0)
        let step: CGFloat = palette ? 48 : 40
        if total == 0 { c.text("No matches", box, 14, .dim, .medium, .center) }
        for offset in first..<max(first, last) {
            let row = CGRect(box.minX, start + CGFloat(offset - first) * step, box.width, step - 2)
            if palette {
                let entry = entries[offset]
                let hover = entry.warning == nil && bind(.dispatch(entry.command), row, entry.title)
                if hover || offset == view.row { c.fill(row, .raised, 7) }
                let keyWidth = min(max(112, c.width(entry.key, 12, .mono)), 215)
                let lines = row.dropping(12, trailing: keyWidth + 24)
                c.text(entry.title, lines.offsetBy(dx: 0, dy: -9), 13.5, .text, .medium)
                c.text(entry.warning ?? entry.detail, lines.offsetBy(dx: 0, dy: 10), 12,
                       entry.warning == nil ? .dim : .amber)
                c.text(entry.key, row.dropping(trailing: 11).right(keyWidth), 12, .blue, .mono, .right)
            } else {
                receiptRow(scene.events[offset], in: row, highlighted: offset == view.row)
            }
        }
        let foot = CGRect(box.minX, box.maxY - 36, box.width, 34)
        let range = total == 0 ? "0" : "\(first + 1)–\(last)"
        c.text("\(range) of \(total)   ·   ↑ ↓ Navigate    ↵ Choose    Esc Dismiss",
               foot.dropping(10, trailing: 85), 12, .dim, .medium)
        if first > 0 { button(foot.right(78).left(36), .page(-1), icon: .left, hint: "Previous page") }
        if last < total { button(foot.right(36), .page(1), icon: .right, hint: "Next page") }
    }
}
