import CoreGraphics
import OfflineDesktop

extension SceneLease {
    var workload: String {
        let noun = quarantined == 1 ? "target" : "targets"
        return "\(outstanding) outstanding  ·  \(quarantined) quarantined \(noun)"
    }
}

extension Surface {
    func tools(_ top: CGFloat) {
        let row = CGRect(pad, top, bounds.width - pad * 2, 36)
        let selected = scene.displays.lazy.filter { !$0.agent }.flatMap(\.windows).first { $0.id == scene.selectedWindow }
        let name = selected?.title ?? "Workspace \(scene.selectedSlot)"
        let width: CGFloat = compact ? 95 : 158
        c.text(name, row.left(width), 13, .note, .bold)
        var x = pad + width + 6
        func cell(_ size: CGFloat, gap: CGFloat = 6) -> CGRect {
            defer { x += size + gap }
            return CGRect(x, row.minY, size, row.height)
        }
        let selectedInk: Ink = .blue
        button(cell(76), .dispatch(.run(.newWindow)), "New", icon: .plus,
               hint: "Add a virtual window in workspace \(scene.selectedSlot)", tint: .text)
        button(cell(91), .open(.split), "Split", icon: .split, hint: "Split, focus or move in a direction", chevron: true)
        let sizes = cell(128)
        c.fill(sizes, .raised, 7)
        button(sizes.left(33), .dispatch(.run(.resize(-5))), icon: .minus, hint: "Shrink this window by 5%", flat: true)
        c.text("Resize", sizes, 12.5, .note, .medium, .center)
        button(sizes.right(33), .dispatch(.run(.resize(5))), icon: .plus, hint: "Grow this window by 5%", flat: true)
        for (label, glyph, action, active) in [
            ("Float", Glyph.float, DesktopAction.float, selected?.floating == true),
            ("Full", .full, .fullscreen, selected?.fullscreen == true),
            ("Solo", .solo, .solo, selected?.solo == true),
        ] {
            button(cell(78), .dispatch(.run(action)), label, icon: glyph, tint: active ? selectedInk : .note,
                   selected: active)
        }
        button(cell(92), .open(.send), "Send", icon: .send, hint: "Send the selected window without following", chevron: true)
        button(cell(82), .dispatch(.run(.close)), "Close", icon: .close, hint: "Close the selected virtual window", tint: .coral)
        let first = scene.selectedSlot > 10
        button(row.right(125), .dispatch(.run(.switchBank)), first ? "Bank 1–10" : "Bank 11–20",
               icon: .right, hint: "Switch to the other bank", tint: .blue)
    }

    func inspectors(_ box: CGRect) {
        let right = box.right(floor(box.width * 0.33))
        let left = box.dropping(trailing: right.width + spacing)
        for panel in [left, right] where c.paints(panel) {
            c.fill(panel, .panel, 12)
            c.outline(panel, .edge.opacity(0.82), 12)
        }
        let title = CGRect(left.minX + 16, left.minY + 8, left.width - 28, 28)
        c.icon(.activity, title.left(19).center(17), .blue)
        c.text("Activity", title.dropping(27), 15, .text, .bold)
        button(title.right(119), .open(.history), "All receipts", icon: .right,
               hint: "Inspect the bounded operation history", tint: .blue, flat: true)
        let rows = CGRect(left.minX + 9, title.maxY + 6, left.width - 18, left.maxY - title.maxY - 14)
        let n = max(1, Int(floor(rows.height / 32)))
        let step = min(38, floor(rows.height / CGFloat(n)))
        if scene.events.isEmpty {
            c.text("Select a workspace or play a scenario to inspect its receipts.", rows, 13, .dim, .body, .center)
        }
        for (index, event) in scene.events.prefix(n).enumerated() {
            receiptRow(event, in: CGRect(rows.minX, rows.minY + CGFloat(index) * step, rows.width, step))
        }
        allocation(right.inset(16, 9))
    }

    func receiptRow(_ event: SceneEvent, in frame: CGRect, highlighted: Bool = false) {
        let action = Action.open(.receipt(event))
        let hover = bind(action, frame, "Inspect \(event.title) at tick \(event.tick)")
        guard c.paints(frame) else { return }
        if hover || highlighted { c.fill(frame, .raised, 6) }
        let row = frame.inset(8, 0)
        c.text("t\(event.tick)", row.left(46), 11.5, .dim, .mono)
        let status = CGRect(row.minX + 41, row.midY - 10, 77, 20)
        tag(status, event.status.rawValue.capitalized, event.status.ink, size: 11.5)
        let width = min(floor(row.width * 0.31), 212)
        c.text(event.title, row.dropping(131).left(width), 13, .text, .medium)
        c.text(event.detail, row.dropping(141 + width, trailing: 14), 12.5, .note)
        c.icon(.right, row.right(12).center(13), .dim)
    }

    private func allocation(_ box: CGRect) {
        let grant = scene.lease
        let active = grant.active
        let title = CGRect(box.minX, box.minY, box.width, 28)
        let label = active ? "Lease \(grant.generation)"
            : grant.cleanupPending ? "Fenced" : grant.suspended ? "Suspended" : "Unassigned"
        c.icon(.spark, title.left(19).center(16), .amber)
        c.text("Agent", title.dropping(26), 15, .text, .bold)
        tag(title.right(86).inset(0, 4), label, active ? .amber : .dim)
        let summary = CGRect(box.minX, title.maxY + 5, box.width, max(20, box.height - 97))
        c.paragraph(grant.summary, summary, 13)
        if active, let display = scene.displays.first(where: \.agent), box.height >= 145 {
            let strip = CGRect(box.minX, title.maxY + 30, box.width, 26)
            let tiny = strip.left(43)
            c.fill(tiny, .base, 4)
            for win in display.windows {
                let sx = tiny.width / CGFloat(display.width)
                let sy = tiny.height / CGFloat(display.height)
                let f = win.frame
                let tile = CGRect(tiny.minX + CGFloat(f.x) * sx, tiny.minY + CGFloat(f.y) * sy,
                                  CGFloat(f.width) * sx, CGFloat(f.height) * sy)
                c.fill(tile.inset(0.8, 0.8), .amber.opacity(win.selected ? 0.85 : 0.38), 2)
            }
            let left = max(0, grant.expires - scene.tick)
            let duration = left == 1 ? "1 tick" : "\(left) ticks"
            let scope = "\(display.workspace)  ·  \(display.windows.count) windows  ·  \(duration) left"
            let countdown = strip.dropping(54)
            leaseLabels.append(countdown.integral)
            c.text(scope, countdown, 12, .note, .medium)
        }
        let tools = CGRect(box.minX, box.maxY - 36, box.width, 32)
        let line = CGRect(box.minX, tools.minY - 26, box.width, 23)
        c.text(grant.workload, line, 12, grant.quarantined > 0 ? .amber : grant.outstanding > 0 ? .violet : .dim, .medium)
        button(tools.left(110), .open(.agent), "Inspect", icon: .inspect, hint: "Inspect allocation, grant and activity")
        if !active && grant.needsRecovery {
            button(tools.right(137), .dispatch(.run(.recover)), "Recover", tint: .amber, selected: true)
            return
        }
        if !active && !grant.canAllocate {
            c.text(scene.displays.count == 1 ? "Attach display" : "Select laptop",
                   tools.right(137), 12, .dim, .medium, .center)
            return
        }
        button(tools.right(active ? 116 : 137), .dispatch(.run(active ? .revoke : .allocate)),
               active ? "Revoke" : "Allocate", icon: active ? .pauseAgent : .plus,
               hint: active ? "Revoke this grant and release the widget" : "Allocate an isolated agent workspace",
               tint: active ? .coral : .amber, selected: true)
    }

    func status() {
        let line = CGRect(pad, bounds.maxY - 38, bounds.width - pad * 2, 32)
        let hint = view.keyboard?.label
            ?? view.pointer.flatMap { point in controls.last { $0.frame.contains(point) }?.label }
        let inputs = scene.inputs
        let owner = "Owner   \(inputs.attempted) attempted  ·  \(inputs.delivered) delivered  ·  \(inputs.withheld) withheld  ·  \(inputs.superseded) superseded"
        c.dot(line.minX + 4, line.midY, 3.5, .mint)
        let width = max(416, min(528, c.width(owner, 12, .medium) + 12))
        c.text(owner, line.dropping(16).left(width), 12, .note, .medium)
        let center = line.dropping(width + 22, trailing: 205)
        if let message = view.hud, view.panel == nil {
            // Reserve the feedback surface between owner counters and input.
            // It never obscures the temporary widget or a readback mismatch.
            let width = min(center.width, c.width(message, 12.5, .medium) + 32)
            let box = CGRect(center.midX - width / 2, center.minY + 2, width, 28)
            c.fill(box, .blue.opacity(0.10), 8)
            c.outline(box, .blue.opacity(0.25), 8)
            c.text(message, box.inset(10, 0), 12.5, .blue, .medium, .center)
        } else if let hint, view.panel == nil {
            c.text(hint, center, 12, .blue, .medium, .center)
        } else {
            c.text(scene.task, center, 12, .dim, .medium, .center)
        }
        let instruction = scene.selectedWindow == 1 ? "Type letters" : "Simulator"
        c.text(instruction, line.right(198).left(88), 12, .dim, .medium, .right)
        button(line.right(99).inset(0, 2), .dispatch(.ownerInput), "Input +1",
               hint: "Count an editor input attempt  ·  no characters are stored", tint: .blue, selected: true)
    }
}
