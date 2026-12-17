import CoreGraphics
import DesktopCore
import ShadowPlanning
import WindowInventory
import WindowPlanner

extension PointRect {
    var label: String { "\(x),\(y)   \(width)×\(height)" }
    var rect: CGRect { CGRect(x: x, y: y, width: width, height: height) }
}

extension Quality {
    var tint: Ink {
        switch self {
        case .verified: .mint
        case .partial, .stale: .amber
        case .conflicting: .coral
        case .unavailable: .dim
        }
    }
}

extension ShadowPhase {
    var tint: Ink {
        switch self {
        case .empty, .choosing: .blue
        case .proposed: .violet
        case .withheld: .amber
        case .invalidated: .coral
        }
    }
}

extension ShadowScene {
    var retained: Bool { (phase == .withheld || phase == .choosing) && rows.contains { $0.proposed != nil } }
}

extension WindowMatch {
    var label: String {
        switch self {
        case .paired: "paired"
        case .metadataOnly: "metadata only"
        case .accessibilityOnly: "Accessibility only"
        case .ambiguous: "ambiguous match"
        }
    }
}

extension Surface {
    func shadowDesk(_ model: ShadowModel) {
        let scene = model.scene
        let inventory = scene.snapshot
        let synthetic = model.source == .fixture
        let brand = modeSelector()
        let source = CGRect(brand + 14, 18, synthetic ? 81 : 102, 25)
        tag(source, synthetic ? "FIXTURE" : "READ ONLY", synthetic ? .amber : .mint)
        let end = bounds.width - pad
        let update = CGRect(end - 118, 14, 118, 34)
        button(update, .refresh, synthetic ? "Reset" : view.needsRestart ? "Restart" : "Refresh", icon: .reset,
               hint: synthetic ? "Reset this synthetic workspace" : "Request a new read-only observation", tint: .text)
        let readings = CGRect(update.minX - 135, 14, 125, 34)
        button(readings, .open(.readings), "Providers", icon: .activity, hint: "Inspect the eleven shared sources")
        let state = CGRect(source.maxX + 13, 13, readings.minX - source.maxX - 25, 36)
        let quality = inventory?.quality ?? .unavailable
        let revision = inventory.map { "  ·  r\($0.revision)" } ?? ""
        let status: String
        if synthetic { status = "Synthetic data" }
        else if view.needsRestart { status = "Observation stopped" }
        else if inventory == nil { status = "Waiting for inventory…" }
        else { status = "Local inventory" }
        c.text(status + "  ·  " + quality.rawValue + revision, state, 13, quality.tint, .medium)
        rail(Rail(shadow: model, frame: layout.nativeRail))

        let main = CGRect(pad, 124, bounds.width - pad * 2, bounds.height - 166)
        let left = main.left(min(368, max(280, floor(main.width * 0.26))))
        let right = main.dropping(left.width + spacing)
        for section in [left, right] {
            c.fill(section, .panel, 13)
            c.outline(section, .edge.opacity(0.85), 13)
        }
        inventoryList(model, left)
        draft(model, right.inset(13, 12))
        let footer = CGRect(pad, bounds.height - 39, main.width, 36)
        draftDamage?.append(footer)
        let hint = view.keyboard?.label
            ?? view.pointer.flatMap { point in controls.last { $0.frame.contains(point) }?.label }
        c.dot(footer.minX + 5, footer.midY, 3.5, .violet)
        c.text("Hypothetical workspace  ·  no verified membership or placement", footer.dropping(17).left(420), 12, .note, .medium)
        let advice = synthetic ? "Synthetic windows and readings only" : "Window contents stay private  ·  no desktop controls"
        c.text(view.panel == nil ? hint ?? advice : advice, footer.dropping(438), 12.5, hint == nil ? .dim : .blue, .medium, .right)
    }

    private func inventoryList(_ model: ShadowModel, _ box: CGRect) {
        let scene = model.scene
        let windows = model.listed
        let header = CGRect(box.minX + 14, box.minY + 11, box.width - 24, 29)
        c.text("Windows", header.left(96), 16, .text, .bold)
        let count = scene.snapshot?.displays.count ?? 0
        button(header.right(124), .open(.inventory), "\(count) display" + (count == 1 ? "" : "s"), icon: .screen,
               hint: "Display coverage, topology, freshness and issues", tint: .blue, flat: true)
        let n = scene.selected.count
        let label = "\(n) of \(scene.snapshot?.windows.count ?? 0) selected"
        let filter = header.offsetBy(dx: 0, dy: 29)
        c.text(label, filter.dropping(trailing: 124), 12, .note)
        button(filter.right(114), .candidates, model.filtered ? "Show all" : "Eligible only",
               hint: model.filtered ? "Show all windows, including refusals" : "Show only current draft candidates",
               tint: .violet, selected: model.filtered, flat: !model.filtered)
        let footer = CGRect(box.minX + 15, box.maxY - 47, box.width - 27, 33)
        let first = ShadowModel.windowsPerPage * model.page
        let last = min(windows.count, first + ShadowModel.windowsPerPage)
        let rows = CGRect(box.minX + 9, header.maxY + 32, box.width - 18, footer.minY - header.maxY - 39)
        if windows.isEmpty {
            let available = model.scene.snapshot != nil
            let message = view.needsRestart ? "The source stopped while hidden. Choose Restart to begin a new observation."
                : model.filtered && available ? "No current candidates. Choose Show all to inspect missing evidence."
                : available ? "No windows in this sample. Open Displays to check coverage or try a fixture under Shadow."
                : "Collecting an inventory with existing permissions. You can switch to a fixture under Shadow."
            c.paragraph(message, rows.inset(9, 15))
        }
        let step = floor(min(70, rows.height / CGFloat(ShadowModel.windowsPerPage)))
        for i in first..<max(first, last) {
            let frame = CGRect(rows.minX, rows.minY + CGFloat(i - first) * step, rows.width, step - 4)
            inventoryRow(windows[i], model, frame)
        }
        let range = windows.isEmpty ? "0" : "\(first + 1)–\(last)"
        c.text("\(range) of \(windows.count) " + (model.filtered ? "eligible" : "windows"), footer.dropping(trailing: 82), 12.5, .dim, .medium)
        if first > 0 { button(footer.right(76).left(35), .inventoryPage(-1), icon: .left, hint: "Previous windows") }
        if last < windows.count { button(footer.right(35), .inventoryPage(1), icon: .right, hint: "More windows") }
    }

    private func inventoryRow(_ window: ObservedWindow, _ model: ShadowModel, _ frame: CGRect) {
        let n = model.scene.selected.firstIndex(of: window.id)
        let selected = n != nil
        let eligible = window.eligible && model.scene.snapshot?.coherent == true
        let area = frame.dropping(trailing: 35)
        let name = model.name(window)
        let id = "W\(window.id.generation)"
        let tip = eligible ? "Include or remove \(id) in the hypothetical workspace"
            : "Show why \(id) cannot be included"
        let hover = bind(.plan(.toggle(window.id)), area, tip)
        if hover || selected {
            c.fill(frame, selected ? .violet.opacity(hover ? 0.18 : 0.10) : .raised, 8)
        }
        let tick = frame.left(36).center(20)
        if let n {
            c.fill(tick, Ink(0x6857BA, role: .blueAction), 5)
            c.text("\(n + 1)", tick, 12, .onAction, .bold, .center)
        } else if eligible {
            c.outline(tick, .dim.opacity(0.7), 5)
        } else {
            c.fill(tick, .amber.opacity(0.13), 5)
            c.text("!", tick, 13, .amber, .bold, .center)
        }
        let row = area.dropping(37, trailing: 2)
        let title = row.offsetBy(dx: 0, dy: -9)
        let suffix = max(34, min(62, c.width(id, 11, .mono)))
        c.text(name, title.dropping(trailing: suffix + 6), 13.5, selected ? .text : .note, .medium)
        c.text(id, title.right(suffix), 11, selected ? .violet : .dim, .mono, .right)
        let display = model.display(window.display).map { "D\($0.number)" } ?? "D?"
        let detail: String
        if model.scene.snapshot?.coherent != true {
            detail = "not current"
        } else if !window.eligible {
            detail = window.issues.first?.displayName ?? window.match.label
        } else {
            let focus = window.focused == true ? "  ·  app focus" : ""
            detail = window.match == .metadataOnly ? "metadata only" : "paired" + focus
        }
        c.text("\(display)  ·  \(detail)", row.offsetBy(dx: 0, dy: 10), 11.5,
               !eligible || window.match == .metadataOnly ? .amber : .dim)
        button(frame.right(34).center(30), .open(.observedWindow(window.id)), icon: .inspect,
               hint: "Inspect \(id) identity, visibility and match quality", tint: .dim, flat: true)
    }

    private func draft(_ model: ShadowModel, _ box: CGRect) {
        let scene = model.scene
        let title = CGRect(box.minX, box.minY, box.width, 34)
        c.text("Draft workspace \(scene.slot)", title.left(180), 16, .text, .bold)
        button(title.right(72), .plan(.clear), "Clear", hint: "Discard the entire hypothetical selection")
        let split = title.right(214).left(133)
        let rebuild = !scene.rows.isEmpty && scene.rows.allSatisfy { $0.proposed != nil }
        let operation = rebuild ? "Rebuild the checked tree from scratch" : "Split the selected tile"
        button(split, .plan(.split(.right)), rebuild ? "Rebuild right" : "Split right", icon: .split,
               hint: operation + " toward the right", primary: true)
        for (index, side) in [Side.left, .up, .down].enumerated() {
            let item = title.right(396 - CGFloat(index) * 60).left(54)
            button(item, .plan(.split(side)), side.rawValue.capitalized, hint: operation + " · " + side.rawValue)
        }
        let banner = CGRect(box.minX, title.maxY + 10, box.width, 50)
        let phase = scene.phase
        let ink = phase.tint
        c.fill(banner, ink.opacity(0.095), 8)
        tag(banner.inset(10, 14).left(84), phase.rawValue.capitalized, ink, size: 11.5)
        let guidance: String
        if view.needsRestart {
            guidance = "The source has stopped. Restart to request a new local sample."
        } else if scene.phase == .empty && scene.snapshot?.coherent == true {
            guidance = "Check two windows in order. Pick a numbered slot above, then choose Split right."
        } else { guidance = scene.reason }
        let note = banner.dropping(105, trailing: 96)
        if c.width(guidance, 12.5) <= note.width {
            c.text(guidance, note, 12.5, .text)
        } else { c.paragraph(guidance, note.inset(0, 6), 12.5, .text) }
        button(banner.right(85).inset(5, 9), .open(.proposal), "Details", icon: .right,
               hint: "Inspect the plan, assumptions and refusal reason", tint: ink, flat: true)

        let step = min(41, floor(box.height * 0.068))
        let table = CGRect(box.minX, box.maxY - 4 * step, box.width, 4 * step)
        let controls = CGRect(box.minX, table.minY - 43, box.width, 32)
        let diagram = CGRect(box.minX, banner.maxY + 9, box.width, controls.minY - banner.maxY - 19)
        let half = floor((diagram.width - 11) / 2)
        // Only these regions can change on a successful, same-selection
        // resize. Publish them with this layout's controls. The footer also
        // changes as the pressed control is released.
        draftDamage = [diagram.right(half), controls.union(table)]
        sketch(model, proposed: false, box: diagram.left(half))
        sketch(model, proposed: true, box: diagram.right(half))
        draftTools(model, controls)
        frameTable(model, table, step)
    }

    private func draftTools(_ model: ShadowModel, _ row: CGRect) {
        let anchor = model.scene.anchor
        let name = anchor.flatMap { model.window($0) }.map { "W\($0.id.generation)  ·  \(model.name($0))" } ?? "Choose a row to edit"
        c.text(name, row.dropping(1, trailing: 436), 13, .note, .medium)
        let item = model.scene.rows.first { $0.id == anchor }
        let solo = model.scene.rows.contains(where: \.masked)
        button(row.right(419).left(87), .open(.move), "Move", hint: "Move the draft anchor", chevron: true)
        button(row.right(324).left(83), .plan(.float), "Float", icon: .float, hint: "Toggle floating in the draft",
               selected: item?.floating == true)
        button(row.right(233).left(82), .plan(.solo), "Solo", icon: .solo, hint: "Toggle solo in the draft",
               selected: solo)
        button(row.right(143).left(67), .plan(.resize(-5)), "−5%", hint: "Shrink the draft anchor")
        button(row.right(68), .plan(.resize(5)), "+5%", hint: "Grow the draft anchor")
    }

    private func frameTable(_ model: ShadowModel, _ box: CGRect, _ step: CGFloat) {
        let scene = model.scene
        let rows = scene.rows
        let base = model.framesPage * ShadowModel.framesPerPage
        let end = min(rows.count, base + ShadowModel.framesPerPage)
        let header = CGRect(box.minX, box.minY, box.width, step)
        let gap: CGFloat = min(222, floor(box.width * 0.26))
        let span = floor((box.width - gap - 96) / 2)
        c.text("Draft member", header.dropping(8).left(gap - 12), 12, .dim, .medium)
        c.text("Current  ·  pt", header.dropping(gap).left(span), 12, .dim, .medium)
        c.text(scene.retained ? "Prior draft  ·  pt" : "Proposed  ·  pt",
               header.dropping(gap + span).left(span), 12, .dim, .medium)
        if base > 0 { button(header.right(73).left(33).inset(0, 1), .framesPage(-1), icon: .left, hint: "Previous frames") }
        if end < rows.count { button(header.right(33).inset(0, 1), .framesPage(1), icon: .right, hint: "More frames") }
        c.fill(CGRect(box.minX, header.maxY - 2, box.width, 1), .edge)
        if rows.isEmpty {
            c.text("Frame changes appear here after planning.", box.offsetBy(dx: 0, dy: step / 2), 13, .dim, .body, .center)
        }
        for index in base..<max(base, end) {
            let item = rows[index]
            let row = CGRect(box.minX, header.maxY + CGFloat(index - base) * step, box.width, step - 1)
            let selected = item.id == scene.anchor
            let hover = bind(.plan(.select(item.id)), row, "Use W\(item.id.generation) as the draft anchor")
            if selected || hover { c.fill(row, selected ? .violet.opacity(0.11) : .raised, 6) }
            let name = model.window(item.id).map(model.name) ?? "Window"
            c.text("W\(item.id.generation)  \(name)", row.dropping(8).left(gap - 16), 12.5,
                   selected ? .violet : .text, .medium)
            c.text(item.current.label, row.dropping(gap).left(span - 5), 11.5, .note, .mono)
            let plan = scene.phase == .proposed || scene.retained ? item.proposed : nil
            c.text(plan?.label ?? "—", row.dropping(gap + span).left(span - 5), 11.5,
                   item.changed ? .violet : .note, .mono)
            let label = scene.retained && plan != nil ? "Retained" : scene.phase == .choosing ? "Checked"
                : scene.phase != .proposed ? "Withheld"
                : item.masked ? "Masked" : item.floating ? "Floating" : item.changed ? "Changed" : "Same"
            tag(row.right(85).inset(5, 5), label, item.masked || scene.retained ? .amber : item.changed ? .violet : .dim)
        }
    }
}
