import AppKit
import DesktopCore
import OfflineDesktop
import WindowInventory

extension RailModule {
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

extension Module {
    var label: String { RailModule(rawValue: rawValue)?.label ?? rawValue }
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

struct RailValue: Equatable {
    let module: RailModule
    let text: String
    let ink: Ink

    init?(_ metric: SceneMetric) {
        guard let id = RailModule(rawValue: metric.module.rawValue) else { return nil }
        module = id
        text = metric.reading
        ink = metric.color
    }

    init(_ value: MetricReading, quality: Quality) {
        module = value.module
        switch quality {
        case .verified: (text, ink) = (value.value, .text)
        case .partial, .stale: (text, ink) = ("~\(value.value)", .amber)
        case .conflicting, .unavailable: (text, ink) = ("?", .dim)
        }
    }
}

// A detached rail description drives the AppKit subview, its parent hit map
// and the offscreen rasterizer. It never calls a provider or holds a window.
struct Rail: Equatable {
    static let height: CGFloat = 34
    struct Slot: Equatable {
        let number: Int
        let focused, visible, assumed: Bool
        let count: Int?
        let quality: Freshness
    }

    let frame: CGRect
    let notch: CGFloat
    let slots: [Slot]
    let metrics: [RailValue]
    let agent: String?
    let grant: String?
    let hypothetical: Bool

    init(display: SceneDisplay, frame: CGRect, scene: DesktopScene) {
        self.frame = CGRect(frame.minX, frame.minY, frame.width, Self.height)
        notch = ceil(CGFloat(display.notch) * CGFloat(display.scale) * frame.width / CGFloat(max(1, display.width)))
        let first = (display.slot ?? 1) > 10 ? 11 : 1
        slots = display.agent || display.standby ? [] : scene.slots.compactMap { slot in
            guard (first..<(first + 10)).contains(slot.number) else { return nil }
            return Slot(number: slot.number, focused: slot.focused, visible: slot.visible, assumed: false,
                        count: slot.occupancy, quality: slot.freshness)
        }
        metrics = display.agent ? [] : scene.metrics.compactMap(RailValue.init)
        agent = display.agent ? "Agent A  /  \(display.workspace)" : nil
        grant = display.agent ? (scene.lease.active ? "Lease \(scene.lease.generation)" : "Cleanup pending") : nil
        hypothetical = false
    }

    init(shadow: ShadowModel, frame: CGRect) {
        self.frame = frame
        let display = shadow.destination
        notch = ceil(CGFloat(display?.notch ?? 0) * frame.width / CGFloat(max(1, display?.frame.width ?? 1)))
        let draft = shadow.scene.slot
        slots = (1...20).map {
            Slot(number: $0, focused: false, visible: false, assumed: $0 == draft, count: nil, quality: .unknown)
        }
        metrics = shadow.metrics.map { RailValue($0, quality: shadow.quality($0)) }
        agent = nil
        grant = nil
        hypothetical = true
    }

    private var left: CGRect {
        CGRect(frame.minX + 8, frame.minY + 4, (frame.width - notch) / 2 - 14, frame.height - 8)
    }
    private var right: CGRect {
        CGRect(frame.maxX - (left.width + 8), left.minY, left.width, left.height)
    }
    private var step: CGFloat {
        let reserve: CGFloat
        if hypothetical {
            reserve = right.width >= 461 ? 55 : 0
        } else {
            reserve = right.width >= 275 ? 76 : right.width >= 221 ? 42 : 0
        }
        return max(0, min(25, floor((right.width - reserve) / CGFloat(max(1, slots.count)))))
    }
    private func cell(_ index: Int) -> CGRect {
        CGRect(right.minX + CGFloat(index) * step, right.minY, step, right.height)
    }
    private var remainder: CGRect { right.dropping(step * CGFloat(slots.count) + 5) }

    var controls: [Control] {
        if agent != nil {
            return [left, right].map { Control(action: .open(.agent), frame: $0, label: "Inspect the agent allocation") }
        }
        var items = [Control]()
        for (i, slot) in slots.enumerated() {
            let n = slot.number
            let count = slot.quality == .current ? slot.count.map(String.init) ?? "unknown" : slot.quality.rawValue
            let total = count == "1" ? "1 window" : "\(count) windows"
            let hint = hypothetical ? "Assume workspace \(n)  ·  actual membership unknown"
                : "Workspace \(n)  ·  \(total)"
            let target: Action = hypothetical ? .plan(.slot(n)) : .dispatch(.run(.select(n)))
            items.append(Control(action: target, frame: cell(i), label: hint))
        }
        let info: Action = .open(hypothetical ? .readings : .telemetry)
        let label = hypothetical ? "Inspect source coverage" : "Inspect eleven simulated providers"
        items.append(Control(action: info, frame: left, label: label))
        if !slots.isEmpty && remainder.width >= 38 {
            items.append(Control(action: info, frame: remainder, label: label))
        }
        return items
    }

    func paint(_ c: Canvas, highlighted: CGRect?, keyboard: Bool = false) {
        guard c.paints(frame) else { return }
        // Native and simulated devices both reserve the full cutout width.
        c.context.saveGState()
        c.context.clip(to: frame)
        let edge = hypothetical ? frame : CGRect(frame.minX, frame.minY, frame.width, frame.height + 12)
        c.context.addPath(edge.path(11))
        c.context.clip()
        c.fill(frame, Ink(0x131522, role: .rail))
        if notch > 0 { c.fill(CGRect(frame.midX - notch / 2, frame.minY - 9, notch, 29), Ink(0x04050B), 8) }
        if let agent {
            if highlighted == left { c.fill(left, .amber.opacity(0.08), 6) }
            c.icon(.spark, left.left(22).center(15), .amber)
            c.text(agent, left.dropping(27), 12, .amber, .medium)
            c.text(grant ?? "", right.dropping(trailing: 26), 12, .note, .medium, .right)
            c.icon(.inspect, right.right(21).center(15), .dim)
        } else {
            for (i, slot) in slots.enumerated() { paint(slot, in: cell(i), on: c, hover: highlighted == cell(i)) }
            readings(c, hover: highlighted)
        }
        if hypothetical { c.outline(edge, .edge, 11) }
        if keyboard, let highlighted { c.outline(highlighted, .blue, 7, 2) }
        c.context.restoreGState()
    }

    private func paint(_ slot: Slot, in cell: CGRect, on c: Canvas, hover: Bool) {
        let mark = cell.inset(0.5, 0)
        if slot.focused {
            c.fill(mark, .blueAction, 5)
        } else if slot.visible || slot.assumed {
            let color: Ink = slot.assumed ? .violet : .mint
            c.fill(mark, color.opacity(0.14), 5)
            c.outline(mark, color.opacity(0.75), 5)
        } else if hover {
            c.fill(mark, .edge, 5)
        }
        let color: Ink = slot.focused ? .onAction : slot.visible ? .mint : slot.assumed ? .violet
            : (slot.count ?? 0) > 0 ? .text : .dim
        c.text(String(slot.number), cell.offsetBy(dx: 0, dy: -1), 12, color, .bold, .center)
        let y = cell.maxY - 4.5
        if slot.quality == .stale {
            c.fill(CGRect(cell.midX - 3, y - 1, 6, 2), .amber, 1)
        } else if slot.quality == .unknown || slot.count == nil {
            c.outline(CGRect(cell.midX - 2, y - 2, 4, 4), slot.assumed ? .violet : .dim, 2)
        } else if let count = slot.count, count > 0 {
            c.dot(cell.midX, y, 1.6, slot.focused ? .onAction : slot.visible ? .mint : .blue)
        }
    }

    private func readings(_ c: Canvas, hover: CGRect?) {
        if hover == left { c.fill(left, .white.opacity(0.05), 6) }
        if slots.isEmpty { c.text("Owner bank on laptop", right, 12, .note, .medium, .right) }
        var occupied: CGFloat = 0
        var batteryAtRight = false, sleepAtRight = false
        for module: RailModule in [.clock, .battery, .sleep] where !slots.isEmpty {
            guard let item = metrics.first(where: { $0.module == module }) else { continue }
            let text = module == .sleep ? "Sleep " + item.text : item.text
            let width = c.width(text, 11, .mono)
            guard width + occupied <= remainder.width else { continue }
            c.text(text, remainder.dropping(trailing: occupied).right(width), 11, item.ink, .mono, .right)
            if module == .battery { batteryAtRight = true }
            if module == .sleep { sleepAtRight = true }
            occupied += width + 7
        }
        var x = left.minX + 5
        if metrics.isEmpty { c.text("No current readings", left.dropping(5, trailing: 24), 12, .dim) }
        for module: RailModule in [.cpu, .memory, .disk, .gpu, .network, .vpn, .volume, .battery, .sleep] {
            if (module == .battery && batteryAtRight) || (module == .sleep && sleepAtRight) { continue }
            guard let item = metrics.first(where: { $0.module == module }) else { continue }
            let labelWidth = c.width(module.label, 10.5, .bold)
            let valueWidth = c.width(item.text, 11.5, .mono)
            guard x + labelWidth + valueWidth + 7 <= left.maxX - 21 else { continue }
            c.text(module.label, CGRect(x, left.minY, labelWidth, left.height), 10.5, .dim, .bold)
            x += labelWidth + 5
            c.text(item.text, CGRect(x, left.minY, valueWidth, left.height), 11.5, item.ink, .mono)
            x += valueWidth + 13
        }
        c.icon(.hardware, left.right(19).center(15), .dim)
    }
}

// A 34-point native child inside the normal preview window. The enclosing
// workbench handles press/release as one gesture across resize and revocation.
// The child never installs a monitor, manages activation or starts a timer.
@MainActor
final class RailView: NSView {
    private var configuration: Rail?
    private var highlight: CGRect?
    private var keyboard = false
    private let type = TypeCache()
    var palette: PreviewPalette? { didSet { needsDisplay = true } }
    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: Rail.height) }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func configure(_ rail: Rail?, focused: CGRect?, keyboard: Bool) {
        guard configuration != rail || highlight != focused || self.keyboard != keyboard else { return }
        if rail == nil || configuration?.grant != rail?.grant { type.invalidate() }
        configuration = rail
        highlight = focused
        self.keyboard = keyboard
        isHidden = rail == nil
        if let rail {
            frame = rail.frame
            needsDisplay = true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let rail = configuration, let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.translateBy(x: -rail.frame.minX, y: -rail.frame.minY)
        rail.paint(Canvas(context: context, type: type, palette: palette), highlighted: highlight, keyboard: keyboard)
        context.restoreGState()
    }
}

extension Surface {
    package static let railHeight = Rail.height

    func rail(_ rail: Rail) {
        let targets = rail.controls
        controls.append(contentsOf: targets)
        if !view.usesRailSubviews || view.panel != nil {
            let hover = targets.first(where: { view.keyboard == $0 || view.pointer.map($0.frame.contains) == true })
            rail.paint(c, highlighted: hover?.frame)
        }
    }

    func drawRails() {
        for rail in view.rails(in: bounds.size) { rail.paint(c, highlighted: nil) }
    }
}
