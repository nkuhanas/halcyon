import Foundation

// A label is constrained to a typed measurement or a fixed unavailable state.
package enum Tint: Sendable {
    case yellow, peach, red, green, maroon, subtext, dim, lavender
}

package struct Label: Equatable, Sendable {
    package let text: String
    package let color: Tint
    package let available: Bool

    private init(_ text: String, _ color: Tint, available: Bool = true) {
        self.text = text
        self.color = color
        self.available = available
    }

    package static func cpu(_ busy: Int?) -> Self {
        guard let busy, (0...100).contains(busy) else { return Label("CPU N/A", .red, available: false) }
        return Label("CPU \(busy)%", busy >= 90 ? .red : busy >= 75 ? .peach : .yellow)
    }

    package static func memory(_ usage: MemoryUse?) -> Self {
        guard let usage else { return Label("RAM N/A", .red, available: false) }
        let tint: Tint = switch usage.percent {
        case 90...: .red
        case 75...: .maroon
        case 65...: .peach
        case 50...: .yellow
        default: .green
        }
        let amount = String(format: "%.1f", usage.gibibytes)
        return Label("RAM \(amount)G \(usage.percent)%", tint)
    }

    package static func disk(_ disk: StartupDisk?) -> Self {
        guard let disk else { return Label("DISK N/A", .red, available: false) }
        let color: Tint = disk.percent >= 95 ? .red : disk.percent >= 85 ? .peach : .subtext
        return Label("DISK \(disk.remainingGB)G \(disk.percent)%", color)
    }

    package static func battery(_ power: Battery?) -> Self {
        if let power, power.supply == .adapter {
            let capacity = power.adapterWatts.map(String.init) ?? "--"
            let charge = power.percent.map(String.init) ?? "--"
            return Label("\(capacity)W \u{F140B} \(charge)%", .green, available: power.percent != nil)
        }
        guard let charge = power?.percent else { return Label("BAT N/A", .dim, available: false) }
        let tint: Tint = charge <= 15 ? .red : charge <= 30 ? .peach : .green
        return Label("BAT \(charge)%", tint)
    }

    package static func clock(_ date: Date, zone: TimeZone) -> Self {
        // Match the existing date(1) layout, including the double space.
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone
        formatter.dateFormat = "EEE MMM dd'  'hh:mm' 'a"
        return Label(formatter.string(from: date), .lavender)
    }
}
