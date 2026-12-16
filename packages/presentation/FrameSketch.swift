import CoreGraphics
import DesktopCore
import ShadowPlanning
import WindowInventory

// This is a vector diagram of rectangles in global points. A display can be
// above or left of the primary. Never mix in local backing-pixel coordinates.
extension Surface {
    func sketch(_ model: ShadowModel, proposed: Bool, box: CGRect) {
        guard c.paints(box) else { return } // Diagram only. No hit targets.
        let plan = model.scene
        let inventory = plan.snapshot
        let destination = model.display(plan.display)
        let windows = model.selection
        let selectedDisplays = Set(windows.compactMap(\.display))
        let devices = proposed ? [destination].compactMap { $0 }
            : (inventory?.displays ?? []).filter { selectedDisplays.isEmpty || selectedDisplays.contains($0.id) }
        let heading = CGRect(box.minX + 3, box.minY, box.width - 6, 27)
        let canvas = CGRect(box.minX, heading.maxY, box.width, box.maxY - heading.maxY)
        let title = proposed ? (plan.retained ? "Prior draft" : "Proposed")
            : inventory?.coherent == false ? "Last seen" : "Observed"
        c.text(title, heading.left(90), 13.5, plan.retained && proposed ? .amber : .text, .bold)
        let subtitle: String
        if devices.count == 1, let device = devices.first {
            subtitle = "D\(device.number)  ·  \(device.frame.width)×\(device.frame.height)  @\(device.scale)×"
        } else if !devices.isEmpty {
            subtitle = "\(devices.count) displays  ·  global points"
        } else {
            subtitle = proposed ? "Awaiting plan" : "No geometry"
        }
        c.text(subtitle, heading.dropping(90), 11.5, .dim, .mono, .right)
        c.fill(canvas, .base, 9)
        c.outline(canvas, .edge, 9)
        let region = canvas.inset(10, 10)
        let world = devices.lazy.filter { $0.frame.valid }.map(\.frame.rect).reduce(CGRect.null) { $0.union($1) }
        guard !world.isNull, !world.isEmpty, !region.isEmpty else {
            if proposed {
                c.icon(.split, region.center(25).offsetBy(dx: 0, dy: -13), .dim)
                let label = plan.phase == .withheld || plan.phase == .invalidated ? "Proposal withheld" : "No proposal yet"
                c.text(label, region.offsetBy(dx: 0, dy: 18), 13, .dim, .medium, .center)
            }
            return
        }
        let scale = min(region.width / world.width, region.height / world.height)
        func transform(_ rect: PointRect) -> CGRect {
            guard rect.valid else { return .zero }
            let area = rect.rect
            return CGRect(region.midX + (area.minX - world.midX) * scale,
                          region.midY + (area.minY - world.midY) * scale,
                          area.width * scale, area.height * scale)
        }
        c.clip(region) {
            for device in devices {
                let screen = transform(device.frame).inset(0.5, 0.5)
                c.fill(screen, Ink(0x1F263B, role: .panel), 5)
                c.outline(screen, Ink(0x556080, role: .edge), 5, 1)
                let usable = transform(device.usable)
                c.fill(usable.inset(1.5, 1.5), Ink(0x171D2E, role: .base), 3)
            }
            if proposed {
                guard plan.phase == .proposed || plan.retained else {
                    c.text("No current proposal", region, 13, .dim, .medium, .center)
                    return
                }
                for item in plan.rows where !item.masked {
                    guard let geometry = item.proposed else { continue }
                    tile(transform(geometry), model: model, id: item.id, accent: .violet, active: item.id == plan.anchor)
                }
            } else if !windows.isEmpty {
                for window in windows {
                    guard let frame = window.frame else { continue }
                    let focused = window.focused == true && model.application(window.app)?.frontmost == true
                    tile(transform(frame), model: model, id: window.id, accent: .blue, active: focused)
                }
            } else {
                // Overview only. Requested membership is empty. Cap paint cost
                // separately from the complete paginated inventory.
                for window in (inventory?.windows ?? []).prefix(64) where window.onScreen == true {
                    guard let frame = window.frame else { continue }
                    let rect = transform(frame)
                    c.fill(rect, .blue.opacity(0.09), 3)
                    c.outline(rect, window.eligible ? .blue : .dim, 3)
                }
            }
        }
    }

    private func tile(_ rect: CGRect, model: ShadowModel, id: WindowID, accent: Ink, active: Bool) {
        guard rect.width > 1, rect.height > 1 else { return }
        let box = rect.inset(0.6, 0.6)
        let ink = accent == .violet ? Ink(0x332E55, role: .proposal) : Ink(0x243654, role: .current)
        c.fill(box, ink.opacity(0.90), 4)
        c.outline(box, active ? accent : accent.opacity(0.72), 4, active ? 2 : 1)
        let label = box.inset(5, 2)
        let name = model.window(id).map(model.name) ?? ""
        let number = "W\(id.generation)"
        let text = label.width >= c.width(name, 12.5, .medium) + 30 ? "\(number)  \(name)" : number
        c.text(text, label, 12.5, active ? .text : accent, .medium, .center)
    }
}
