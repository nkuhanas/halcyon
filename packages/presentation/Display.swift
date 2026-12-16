import CoreGraphics
import Foundation
import OfflineDesktop

extension Surface {
    func screen(_ display: SceneDisplay, _ frame: CGRect) {
        let content = CGRect(frame.minX, frame.minY + Self.railHeight, frame.width, frame.height - Self.railHeight)
        c.clip(frame) {
            // A tiling scene exposes only narrow gutters. Avoid rasterizing a
            // wallpaper under opaque windows on every interaction.
            if c.paints(content) {
                if display.windows.allSatisfy(\.floating) {
                    wallpaper(content, agent: display.agent)
                } else {
                    c.fill(content, display.agent ? Ink(0x633E43) : Ink(0x37477C))
                }
            }
            rail(Rail(display: display, frame: frame, scene: scene))
            c.clip(content) {
                let rail = Int(Self.railHeight) * display.scale
                let xScale = content.width / CGFloat(max(1, display.width))
                let yScale = content.height / CGFloat(max(1, display.height - rail))
                func mapped(_ frame: SceneRect) -> CGRect {
                    CGRect(content.minX + CGFloat(frame.x) * xScale,
                           content.minY + CGFloat(frame.y - rail) * yScale,
                           CGFloat(frame.width) * xScale, CGFloat(frame.height) * yScale).intersection(content)
                }
                if display.windows.isEmpty { emptySpace(content, display) }
                var widgetBounds = CGRect.zero
                for window in display.windows {
                    let target = mapped(window.frame)
                    guard !target.isEmpty else { continue }
                    if target.width * target.height > widgetBounds.width * widgetBounds.height {
                        widgetBounds = target
                    }
                    windowBody(window, display, target)
                }
                for window in display.windows {
                    if let observed = window.divergentFrame {
                        divergence(mapped(observed))
                    }
                }
                if display.agent, scene.lease.active, let widget = scene.lease.widget {
                    widgetView(widget, in: widgetBounds.width >= 195 && widgetBounds.height >= 190 ? widgetBounds : content)
                }
            }
        }
        // Cover only the four corners. A rounded clipping mask on this
        // entire screen would be blended into every individual leaf.
        guard c.paints(frame) else { return }
        c.context.setFillColor(c.resolve(.base))
        c.context.addRect(frame)
        c.context.addPath(frame.path(12))
        c.context.fillPath(using: .evenOdd)
        c.outline(frame, .white.opacity(0.12), 12)
    }

    // The solid tiles stay on the last verified tree. Use a distinct contour
    // for the observed, divergent frame without giving it an action target.
    private func divergence(_ observed: CGRect) {
        guard !observed.isEmpty else { return }
        c.context.saveGState()
        c.context.setLineDash(phase: 0, lengths: [6, 4])
        c.outline(observed, .amber, 8, 2.5)
        c.context.restoreGState()

    }

    private func wallpaper(_ box: CGRect, agent: Bool) {
        // Vector folds keep the fixture background sharp at any scale. No images
        // from the host, network or a capture API are used.
        let near: Ink = agent ? Ink(0x8D5541) : Ink(0x3D54A7)
        let far: Ink = agent ? Ink(0x433259) : Ink(0x493679)
        c.gradient(box, near, far)
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: box.minX + x * box.width, y: box.minY + y * box.height)
        }
        c.polygon([p(0, 0), p(0.46, 0.04), p(0.84, 1), p(0, 1)], agent ? Ink(0x774D52) : Ink(0x46539F))
        c.polygon([p(0, 0.86), p(0.74, 0), p(1, 0), p(1, 1), p(0, 1)], agent ? Ink(0x59415C) : Ink(0x45387F))
        c.polygon([p(0.2, 1), p(1, 0.12), p(1, 1)], agent ? Ink(0x3C3152) : Ink(0x2F2A5E))
        c.polygon([p(0, 0.56), p(0.68, 1), p(0, 1)], agent ? Ink(0x482F43) : Ink(0x2E3D75))
    }

    private func emptySpace(_ content: CGRect, _ display: SceneDisplay) {
        let number = display.slot.map { "Workspace \($0)" } ?? display.workspace
        let r = CGRect(content.midX - 142, content.midY - 54, 284, 108)
        c.text(number, CGRect(r.minX, r.minY, r.width, 34), 21, .white, .bold, .center)
        if let slot = display.slot {
            let active = slot == scene.selectedSlot
            button(CGRect(r.midX - 84, r.midY, 168, 34),
                   .dispatch(.run(active ? .newWindow : .select(slot))),
                   active ? "Add a window" : "Select workspace", icon: active ? .plus : .right, tint: .text)
        } else if display.standby {
            c.text("Workspaces 11–20 stay on the laptop.", CGRect(r.minX - 30, r.minY + 32, r.width + 60, 24),
                   13, .white, .medium, .center)
            button(CGRect(r.midX - 92, r.midY + 13, 184, 34), .dispatch(.run(.switchBank)),
                   "Return to bank 1–10", icon: .left, tint: .text)
        } else if scene.lease.cleanupPending {
            c.text("Private content hidden · frames unconfirmed",
                   CGRect(r.minX - 40, r.minY + 30, r.width + 80, 24), 13, .white, .medium, .center)
            button(CGRect(r.midX - 84, r.midY + 12, 168, 34),
                   .dispatch(.run(.recover)), "Recover", tint: .amber)
        } else {
            c.text("No active windows", r.offsetBy(dx: 0, dy: 18), 13, .text, .medium, .center)
        }
    }

    private func windowBody(_ win: SceneWindow, _ display: SceneDisplay, _ box: CGRect) {
        let agent = display.agent
        let accent = display.accent
        let selection: Action = agent ? .open(.agent) : .dispatch(.run(.pick(win.id)))
        let selected = win.selected
        let hover = bind(selection, box, agent ? "Inspect the allocation" : "Select \(win.title)")
        guard c.paints(box) else { return }
        let headerHeight: CGFloat = min(30, box.height)
        let title = CGRect(box.minX, box.minY, box.width, headerHeight)
        let radius = min(8, min(box.width, box.height) / 2)
        c.clip(box) {
            c.fill(box, win.app == .editor ? Ink(0x181D2A, role: .editor) : Ink(0x12141F, role: .terminal), radius)
            c.clip(title) {
                c.fill(box, selected ? (agent ? Ink(0x3F3333, role: .warning) : Ink(0x243253, role: .current)) : Ink(0x252838, role: .selection), radius)
            }
            if title.width > 150, title.height >= 20 {
                for (n, ink) in [Ink.coral, .amber, .mint].enumerated() {
                    c.dot(title.minX + 13 + CGFloat(n) * 10, title.midY, 2.8, ink.opacity(selected ? 0.92 : 0.55))
                }
            }
            let type = win.solo ? "Solo" : win.fullscreen ? "Full" : win.floating ? "Float" : ""
            let tail: CGFloat = type.isEmpty ? 0 : 50
            let leading: CGFloat = title.width > 150 ? 43 : 7
            c.text(win.title, title.dropping(leading, trailing: 7 + tail), 12,
                   selected ? .text : .note, .medium, .left)
            if !type.isEmpty, box.width > 130 {
                tag(title.right(51).inset(5, 5), type, accent)
            }
            guard box.height > 48, box.width >= 95 else { return }
            let inner = CGRect(box.minX + 12, title.maxY + 6, box.width - 24, box.maxY - title.maxY - 12)
            c.clip(inner) {
                let status = CGRect(inner.minX, inner.maxY - 21, inner.width, 21)
                c.text(win.detail, status, 11.5, .dim, .medium)
                let body = CGRect(inner.minX, inner.minY, inner.width, status.minY - inner.minY - 4)
                guard body.height > 14 else { return }
                c.clip(body) {
                    switch win.app {
                    case .editor: editor(body, inputs: win.inputs, active: selected)
                    case .ghostty, .terminal: terminal(win.app, body, agent: agent)
                    case .yazi: files(body, win.tab)
                    case .agent: agentTask(body)
                    case .notes, .browser: notes(body, agent: agent)
                    }
                }
            }
        }
        if selected || hover {
            c.outline(box, selected ? accent : .white.opacity(0.5), radius, selected ? 2 : 1)
        } else {
            c.outline(box, .white.opacity(0.13), radius)
        }
    }

    private static let draft = "// Verify both branches\nlet edits = plan.changes\nfor edit in edits {\n  inspect(edit.before)\n  inspect(edit.after)\n}\n// Done"

    // One delivered input usually changes only the final line and status.
    // A newline can scroll every source row. Any larger jump, unsupported
    // tile size or uncertain layout falls back conservatively.
    static func editorDamage(in frame: CGRect, old: Int, new: Int) -> CGRect? {
        guard frame.width >= 95, frame.height > 48 else { return nil }
        let interior = CGRect(frame.minX + 8, frame.minY + 31, frame.width - 16, frame.height - 34).integral
        guard old >= 0, new == old + 1 else { return interior }
        let prefix = draft.prefix(new)
        guard prefix.last != "\n" else { return interior }
        let lines = 13 + prefix.lazy.filter { $0 == "\n" }.count
        let visible = min(lines, Int((frame.height - 67) / 18))
        guard visible > 0 else { return interior }
        let top = frame.minY + 32 + CGFloat(visible - 1) * 18
        return CGRect(interior.minX, top, interior.width, interior.maxY - top).integral
    }

    // Only the editor receiving simulated owner input advances its draft.
    // The cursor follows that document, including in the compact layout.
    private func editor(_ box: CGRect, inputs: Int, active: Bool) {
        var rows: [(String, Ink)] = [
            ("import DesktopCore", .violet), ("", .text), ("struct Workspace {", .blue),
            ("  let id: SpaceID", .note), ("  let tree: Layout", .note), ("}", .blue), ("", .text),
            ("// Plan before applying", .mint), ("let plan = try split(", .violet),
            ("  at: anchor,", .text), ("  side: .right", .amber), (")", .violet),
        ]
        for line in Self.draft.prefix(inputs).split(separator: "\n", omittingEmptySubsequences: false) {
            rows.append((String(line), line.hasPrefix("//") ? .mint : .text))
        }
        let visible = min(rows.count, Int(box.height / 18))
        let offset = rows.count - visible
        for i in 0..<visible {
            let line = CGRect(box.minX, box.minY + CGFloat(i) * 18, box.width, 18)
            let (source, color) = rows[i + offset]
            c.text(String(30 + offset + i), line.left(17), 10.5, .dim, .mono, .right)
            c.text(source, line.dropping(27), 12, color, .mono)
            let x = line.minX + 28 + c.width(source, 12, .mono)
            if active, i == visible - 1, x + 2 <= line.maxX {
                c.fill(CGRect(x, line.minY + 2, 1.5, 14), .blue)
            }
        }
    }

    private func terminal(_ app: AppKind, _ box: CGRect, agent: Bool) {
        let tmux = app == .terminal
        let lines: [(String, Ink)] = [
            (tmux ? "tmux  /  build" : "halcyon  /  workspace", .mint),
            (tmux ? "❯ swift build" : "❯ ls", .text),
            (tmux ? "Building for debug…" : "apps/     docs/    packages/", .blue),
            (tmux ? "Compiling WindowPlanner" : "tests/    tools/", .blue),
            ("", .text), (tmux ? (agent ? "agent  ·  build" : "tmux  ·  pane 3") : "❯ ▍", agent ? .amber : .mint),
        ]
        for (i, pair) in lines.enumerated() where CGFloat(i + 1) * 20 <= box.height {
            c.text(pair.0, CGRect(box.minX, box.minY + CGFloat(i) * 20, box.width, 20), 12, pair.1, .mono)
        }
    }

    private func notes(_ box: CGRect, agent: Bool) {
        let lines = agent
            ? ["Check window placement", "Verify readback", "Return a receipt"]
            : ["Choose an empty workspace", "Add a window and split it", "Try Float or Solo", "Send without following"]
        c.text(agent ? "Review" : "Workspace guide", CGRect(box.minX, box.minY, box.width, 28), 16, .text, .bold)
        for (i, line) in lines.enumerated() where CGFloat(i + 1) * 24 + 35 <= box.height {
            let row = CGRect(box.minX, box.minY + 35 + CGFloat(i) * 24, box.width, 24)
            c.dot(row.minX + 4, row.midY, 2.3, agent ? .amber : .violet)
            c.text(line, row.dropping(15), 12.5, .note)
        }
    }

    private func files(_ box: CGRect, _ tab: SimulatedYazi.Tab?) {
        let header = CGRect(box.minX, box.minY, box.width, 24)
        c.icon(.folder, header.left(22).center(15), .mint)
        c.text(tab?.directory ?? "No tab", header.dropping(27), 12, .mint, .mono)
        guard let tab, tab.loaded else { return }
        let rowHeight = min(24, max(16, floor((box.height - 25) / CGFloat(max(1, tab.entries.count)))))
        for (i, file) in tab.entries.enumerated() where CGFloat(i + 1) * rowHeight + 25 <= box.height {
            let row = CGRect(box.minX, box.minY + 25 + CGFloat(i) * rowHeight, box.width, rowHeight)
            if file == tab.hover { c.fill(row, .blueAction, 5) }
            if tab.selection.contains(file) { c.icon(.check, row.left(24).center(14), .mint) }
            c.text(file, row.dropping(25), 12, .text, .mono)
        }
        if box.height > 134 {
            c.text("Blue row = hover   ·   ✓ selected", CGRect(box.minX, box.minY + 112, box.width, 20), 11, .dim)
        }
    }

    private func agentTask(_ box: CGRect) {
        c.text("Task T", CGRect(box.minX, box.minY, box.width, 28), 17, .text, .bold)
        c.text("Scoped workspace", CGRect(box.minX, box.minY + 30, box.width, 25), 12, .amber, .medium)
        if box.height >= 174 {
            c.paragraph(scene.lease.summary, CGRect(box.minX, box.minY + 66, box.width, box.height - 144), 13, .note)
        }
    }

    private func widgetView(_ message: String, in rect: CGRect) {
        let width = min(rect.width - 24, 265)
        let frame = CGRect(rect.midX - width / 2, rect.maxY - 91, width, 49)
        let over = bind(.open(.agent), frame, "Inspect the private status widget")
        c.fill(frame, Ink(0x31282B, role: .warning), 9)
        c.outline(frame, .amber.opacity(over ? 0.9 : 0.55), 9)
        c.icon(.spark, frame.left(37).center(16), .amber)
        c.text("PRIVATE WIDGET", CGRect(frame.minX + 36, frame.minY + 6, width - 46, 14), 10, .amber, .bold)
        let label = CGRect(frame.minX + 36, frame.minY + 20, width - 46, 22)
        leaseLabels.append(label.integral)
        c.text(message, label, 12, .text, .medium)
    }
}
