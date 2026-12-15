import CoreGraphics
import OfflineDesktop

extension Module {
    var label: String {
        switch self {
        case .cpu: "CPU"
        case .memory: "RAM"
        case .gpu: "GPU"
        case .disk: "Disk"
        case .volume: "Volume"
        case .network: "Network"
        case .vpn: "VPN"
        case .clock: "Clock"
        case .battery: "Battery"
        case .sleep: "Sleep"
        case .workspaces: "Workspaces"
        }
    }
}

extension SceneMetric {
    var reading: String {
        switch freshness {
        case .current: value
        case .unknown: "?"
        case .stale: "~\(value)"
        }
    }
    var color: Ink {
        switch freshness {
        case .current: .text
        case .stale: .amber
        case .unknown: .dim
        }
    }
}

extension Surface {
    static let railHeight: CGFloat = 34

    func drawRails() {
        for (index, display) in scene.displays.enumerated() {
            rail(display, screenBox(index))
        }
    }

    func rail(_ display: SceneDisplay, _ frame: CGRect) {
        let row = CGRect(frame.minX, frame.minY, frame.width, Self.railHeight)
        let notch = ceil(CGFloat(display.notch * display.scale) * frame.width / CGFloat(max(1, display.width)))
        let screenCut = CGRect(row.midX - notch / 2, row.minY - 9, notch, 29)
        let divider = notch > 0 ? screenCut.minX : row.midX
        c.fill(row, Ink(0x131522))
        if notch > 0 { c.fill(screenCut, Ink(0x04050B), 8) }
        let left = CGRect(row.minX + 8, row.minY + 4, divider - row.minX - 14, row.height - 8)
        let right = CGRect(row.maxX - (left.width + 8), left.minY, left.width, left.height)
        if display.agent {
            if bind(.open(.agent), left, "Inspect the agent allocation") {
                c.fill(left, .amber.opacity(0.08), 6)
            }
            c.icon(.spark, left.left(22).center(15), .amber)
            c.text("Agent A  /  \(display.workspace)", left.dropping(27), 12, .amber, .medium)
            let status = scene.lease.active ? "Lease \(scene.lease.generation)" : "Cleanup pending"
            c.text(status, right.dropping(trailing: 26), 12, .note, .medium, .right)
            c.icon(.inspect, right.right(21).center(15), .dim)
            _ = bind(.open(.agent), right, "Inspect the agent allocation")
            return
        }

        // Preserve ten stable activation targets before spending any horizontal
        // space on secondary telemetry. The inspector always has the full set.
        let first = (display.slot ?? 1) > 10 ? 11 : 1
        let reserved: CGFloat = right.width >= 275 ? 76 : right.width >= 221 ? 42 : 0
        let step = min(25, floor((right.width - reserved) / 10))
        let start = right.minX
        for index in 0..<10 {
            let number = first + index
            let cell = CGRect(start + CGFloat(index) * step, right.minY, step, right.height)
            guard let slot = scene.slots.first(where: { $0.number == number }) else { continue }
            let mark = cell.inset(0.5, 0)
            let count = slot.freshness == .current ? slot.occupancy.map(String.init) ?? "unknown" : slot.freshness.rawValue
            let hint = "Workspace \(number)  ·  \(count) windows"
            let hover = bind(.dispatch(.run(.select(number))), cell, hint)
            if slot.focused {
                c.fill(mark, .blueAction, 5)
            } else if slot.visible {
                c.fill(mark, .mint.opacity(0.14), 5)
                c.outline(mark, .mint.opacity(0.72), 5)
            } else if hover {
                c.fill(mark, .edge, 5)
            }
            let color: Ink = slot.focused ? .white : slot.visible ? .mint : (slot.occupancy ?? 0) > 0 ? .text : .dim
            c.text(String(number), cell.offsetBy(dx: 0, dy: -1), 12, color, .bold, .center)
            let y = cell.maxY - 4.5
            if slot.freshness == .stale {
                c.fill(CGRect(cell.midX - 3, y - 1, 6, 2), .amber, 1)
            } else if slot.freshness == .unknown || slot.occupancy == nil {
                c.outline(CGRect(cell.midX - 2, y - 2, 4, 4), .dim, 2)
            } else if let count = slot.occupancy, count > 0 {
                c.dot(cell.midX, y, 1.6, slot.signal)
            }
        }
        let remainder = right.dropping(step * 10 + 5)
        var occupied: CGFloat = 0
        for module: Module in [.clock, .battery, .sleep] {
            guard let item = scene.metrics.first(where: { $0.module == module }) else { continue }
            let text = module == .sleep ? "Sleep " + item.reading : item.reading
            let width = c.width(text, 11, .mono)
            guard width + occupied <= remainder.width else { continue }
            c.text(text, remainder.dropping(trailing: occupied).right(width), 11, item.color, .mono, .right)
            occupied += width + 7
        }
        if occupied > 0 {
            bind(.open(.telemetry), remainder, "Inspect the simulated providers")
        }
        if bind(.open(.telemetry), left, "Inspect all eleven simulated modules") {
            c.fill(left, .white.opacity(0.05), 6)
        }
        var x = left.minX + 5
        for module: Module in [.cpu, .memory, .disk, .gpu, .network, .vpn, .volume, .battery, .sleep] {
            guard let item = scene.metrics.first(where: { $0.module == module }) else { continue }
            let labelWidth = c.width(module.label, 10.5, .bold)
            let valueWidth = c.width(item.reading, 11.5, .mono)
            guard x + labelWidth + valueWidth + 7 <= left.maxX - 21 else { continue }
            c.text(module.label, CGRect(x, left.minY, labelWidth, left.height), 10.5, .dim, .bold)
            x += labelWidth + 5
            c.text(item.reading, CGRect(x, left.minY, valueWidth, left.height), 11.5, item.color, .mono)
            x += valueWidth + 13
        }
        c.icon(.hardware, left.right(19).center(15), .dim)
    }
}
