import CoreGraphics
import DesktopCore
import ShadowPlanning
import WindowInventory
import WindowPlanner

extension Surface {
    func inspectShadow(_ panel: Panel, _ box: CGRect) {
        if panel == .source {
            let sample = CGRect(box.minX, box.minY, box.width, 99)
            let native = sample.offsetBy(dx: 0, dy: 108)
            for (location, title, description, action, label, color) in [
                (sample, "Synthetic inventory", "Plan a split and explore a refusal with sample windows. No observer runs.",
                 ShadowSource.fixture, "Try a fixture", Ink.amber),
                (native, "Local observation", "Read window metadata, displays and system readings using existing permissions. No prompts or writes.",
                 .native, "Read my windows", Ink.mint),
            ] {
                c.fill(location, .raised, 10)
                c.text(title, CGRect(location.minX + 15, location.minY + 9, 310, 24), 15, .text, .bold)
                let note = CGRect(location.minX + 15, location.minY + 33, location.width - 210, 60)
                c.paragraph(description, note, 12.5)
                button(location.right(182).inset(14, 31), .mode(action), label, tint: color, selected: true)
            }
            c.paragraph("Layouts are hypothetical. Halcyon collects no screen contents or window titles. Switching sources or returning to Simulator discards your draft. Hiding this window stops observation.", CGRect(box.minX + 2, box.minY + 225, box.width - 4, 76), 13)
            return
        }
        guard let model = view.shadow else { return }
        switch panel {
        case .inventory: displays(model, box)
        case .observedWindow(let id): windowEvidence(id, model, box)
        case .readings: readings(model, box)
        case .proposal: proposal(model, box)
        case .move:
            for (i, side) in Side.allCases.enumerated() {
                button(CGRect(box.minX + CGFloat(i) * 127, box.minY + 2, 120, 34), .plan(.move(side)),
                       side.rawValue.capitalized, hint: "Move the draft anchor \(side.rawValue)")
            }
            c.text("Only the hypothetical layout changes.", CGRect(box.minX, box.maxY - 34, box.width, 30),
                   13, .note, .medium, .center)
        default: break
        }
    }

    private func displays(_ model: ShadowModel, _ box: CGRect) {
        guard let report = model.scene.snapshot else {
            c.text("No inventory available. Try a fixture under Shadow.", box, 13, .note, .body, .center)
            return
        }
        let title = CGRect(box.minX, box.minY, box.width, 26)
        let origin = model.source == .fixture ? "Synthetic" : "Local"
        let label = "\(origin)  ·  epoch \(report.stamp.epoch)  ·  seq \(report.stamp.sequence)  ·  topology \(report.topology)  ·  revision \(report.revision)"
        c.text(label, title.dropping(trailing: 120), 13.5, .text, .medium)
        tag(title.right(110).inset(0, 1), report.quality.rawValue, report.quality.tint)
        let windows = report.windows
        let eligible = windows.filter(\.eligible).count
        let age = model.now >= report.sampledAt ? "\((model.now - report.sampledAt) / 1_000_000) ms" : "unknown"
        let coverage = "\(report.applications.count) apps  ·  \(windows.count) windows  ·  \(eligible) candidates  ·  age at update \(age)  ·  TTL \(report.ttl / 1_000_000) ms"
        c.text(coverage, title.offsetBy(dx: 0, dy: 29), 12.5, .note)
        let issues = report.issues.isEmpty ? "No collection issues reported" : report.issues.map(\.displayName).joined(separator: " · ")
        c.paragraph(issues, CGRect(box.minX, box.minY + 62, box.width, 53), 12, report.issues.isEmpty ? .note : .amber)
        let row = CGRect(box.minX, box.minY + 118, box.width, 33)
        c.text("Display", row.left(200), 12, .dim, .medium)
        c.text("Global frame  ·  pt", row.dropping(214), 12, .dim, .medium)
        c.text("Usable frame  ·  pt", row.dropping(435), 12, .dim, .medium)
        c.text("Scale / notch", row.right(120), 12, .dim, .medium, .right)
        let start = min(report.displays.count, view.row * Preview.pageSize)
        let end = min(start + Preview.pageSize, report.displays.count)
        for i in start..<end {
            let display = report.displays[i]
            let line = row.offsetBy(dx: 0, dy: CGFloat(i - start + 1) * 34)
            let name = "D\(display.number)  ·  g\(display.id.generation)" + (display.main ? "  ·  main" : "")
            c.icon(display.builtIn ? .laptop : .screen, line.left(23).center(17), .blue)
            c.text(name, line.dropping(27).left(178), 12.5, .text, .medium)
            c.text(display.frame.label, line.dropping(214).left(214), 12, .note, .mono)
            c.text(display.usable.label, line.dropping(435).left(214), 12, .note, .mono)
            c.text("\(display.scale)×  /  \(display.notch) pt", line.right(120), 12, .note, .mono, .right)
        }
        let endLine = CGRect(box.minX, box.maxY - 41, box.width, 34)
        if start > 0 { button(endLine.right(75).left(34), .page(-1), icon: .left, hint: "Previous displays") }
        if end < report.displays.count { button(endLine.right(34), .page(1), icon: .right, hint: "Next displays") }
        c.text("Top-left global points. Visible windows do not establish workspace membership.",
               endLine.dropping(trailing: 95), 12.5, .dim, .medium)
    }

    private func windowEvidence(_ id: WindowID, _ model: ShadowModel, _ box: CGRect) {
        guard let item = model.window(id) else { return }
        let app = model.application(item.app)
        let slot = model.scene.selected.contains(id) ? "Assumed slot \(model.scene.slot)" : "Outside the draft"
        let current = model.scene.snapshot?.isCurrent(at: model.now) == true
        let eligible = item.eligible && current
        c.text(model.name(item) + "   ·   W\(id.generation)", CGRect(box.minX, box.minY, box.width - 155, 29), 16, .text, .bold)
        tag(CGRect(box.maxX - 143, box.minY + 2, 143, 25), eligible ? "Candidate" : "Unavailable",
            eligible ? .mint : .amber)
        func answer(_ value: Bool?) -> String { value == nil ? "?" : value == true ? "yes" : "no" }
        let display = model.display(item.display).map { "D\($0.number) · g\($0.id.generation)" } ?? "unknown"
        let access = app?.accessibility == .timedOut ? "timed out" : app?.accessibility.rawValue ?? "unknown"
        let rows = [
            ("Lifetime", "epoch \(id.epoch) · g\(id.generation) · process birth " + (item.app.birth > 0 ? "known" : "unknown")),
            ("Evidence", "\(item.match.label) · \(item.role.rawValue) · AX \(access)"),
            ("Frame", (item.frame?.label ?? "unknown") + " · pt · " + display),
            ("Visibility", "On screen \(answer(item.onScreen)) · hidden \(answer(item.hidden)) · minimized \(answer(item.minimized))"),
            ("Attention", "App frontmost \(answer(app?.frontmost)) · window focused \(answer(item.focused))"),
            ("Membership", "Unknown · " + slot),
        ]
        for (i, pair) in rows.enumerated() {
            let frame = CGRect(box.minX, box.minY + 40 + CGFloat(i) * 33, box.width, 33)
            c.text(pair.0, frame.left(123), 13, .dim, .medium)
            c.text(pair.1, frame.dropping(125), 13, .note)
        }
        var notes = item.issues.map(\.displayName)
        if !current { notes.insert("Expired or unavailable inventory", at: 0) }
        if item.match == .metadataOnly { notes.append("Server metadata only. No independent AX pairing.") }
        if notes.isEmpty { notes.append("Identity applies to this observation only. No placement or membership verified.") }
        c.paragraph(notes.joined(separator: " · "), CGRect(box.minX, box.minY + 254, box.width, 87), 13,
                    eligible ? .note : .amber)
        let text = model.scene.selected.contains(id) ? "Remove from draft" : eligible ? "Include in draft" : "Check refusal"
        button(CGRect(box.minX, box.maxY - 45, 164, 36), .plan(.toggle(id)), text, tint: .violet, selected: true)
    }

    private func readings(_ model: ShadowModel, _ box: CGRect) {
        let label = model.source == .fixture ? "Synthetic readings" : "Local readings"
        c.text(label + "   ·   age at last update", CGRect(box.minX, box.minY, box.width, 26), 13, .text, .medium)
        for (index, module) in RailModule.allCases.enumerated() {
            let metric = model.metrics.first { $0.module == module }
            let row = CGRect(box.minX, box.minY + 31 + CGFloat(index) * 32, box.width, 32)
            let quality = metric.map(model.quality) ?? .unavailable
            let value = metric.map { RailValue($0, quality: quality).text } ?? "?"
            let age = metric?.sampledAt.flatMap { model.now >= $0 ? "\((model.now - $0) / 1_000_000) ms" : nil } ?? "—"
            c.text(module.label, row.left(94), 13, .text, .medium)
            c.text(value, row.dropping(95).left(109), 12, quality == .verified ? .text : quality.tint, .mono)
            tag(row.dropping(208).left(93).inset(0, 5), quality.rawValue, quality.tint)
            c.text(age, row.dropping(306).left(79), 11, .dim, .mono, .right)
            c.text(metric?.detail ?? "No reading available", row.dropping(400), 12.5, .note)
        }
        c.text("Read-only  ·  Ring = unknown occupancy  ·  Violet = assumed workspace  ·  ~ = stale or partial",
               CGRect(box.minX, box.maxY - 38, box.width, 28), 12.5, .dim, .medium, .center)
    }

    private func proposal(_ model: ShadowModel, _ box: CGRect) {
        let draft = model.scene
        let selected = draft.selected.map { "W\($0.generation)" }.joined(separator: "   →   ")
        let title = "Slot \(draft.slot)  ·  \(draft.selected.count) assumed members"
        c.text(title, CGRect(box.minX, box.minY, box.width - 140, 28), 16, .text, .bold)
        tag(CGRect(box.maxX - 130, box.minY + 2, 130, 24), draft.phase.rawValue.capitalized, draft.phase.tint)
        c.paragraph(draft.reason, CGRect(box.minX, box.minY + 39, box.width, 84), 13.5, .text)
        c.text(selected.isEmpty ? "No checked windows" : "Checked order   ·   " + selected, CGRect(box.minX, box.minY + 132, box.width, 29),
               13, .violet, .medium)
        let tree = CGRect(box.minX, box.minY + 170, box.width, 94)
        c.fill(tree, .base, 8)
        let retained = draft.retained ? "Prior tree retained    " : ""
        c.paragraph(draft.tree.isEmpty ? "No current layout" : retained + draft.tree, tree.inset(13, 9), 12.5, .note)
        c.paragraph("Only checked windows enter the draft. Unchecked windows stay unmanaged. All positions are proposals. Halcyon sends no window or focus commands.", CGRect(box.minX, box.maxY - 61, box.width, 61), 13)
    }
}
