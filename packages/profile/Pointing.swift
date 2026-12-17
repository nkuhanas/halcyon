import Foundation

/// Hardware model shared by the profile reader, settings editor and writer.
/// Physical service identifiers belong to one attachment and never enter a profile.
package struct PointerDevice: Codable, Hashable, Sendable {
    package enum Kind: String, Codable, Sendable { case usbMouse, bluetoothMouse, builtInTrackpad }
    package let kind: Kind
    package let vendor, product: UInt16

    package init(_ kind: Kind, _ vendor: UInt16, _ product: UInt16) {
        self.kind = kind
        self.vendor = vendor
        self.product = product
    }

    package var valid: Bool {
        kind == .builtInTrackpad ? true : vendor != 0 && product != 0
    }
}

/// Hundredths avoid accidental changes when saving slider positions.
/// Trackpads do not accept a mouse resolution or a wheel direction.
package struct PointerTuning: Codable, Equatable, Sendable {
    package var speed: Int?
    package var acceleration: Int
    package var reverseVertical: Bool

    package init(speed: Int? = nil, acceleration: Int, reverseVertical: Bool = false) {
        self.speed = speed
        self.acceleration = acceleration
        self.reverseVertical = reverseVertical
    }

    package func valid(for device: PointerDevice) -> Bool {
        guard (0...300).contains(acceleration) else { return false }
        if device.kind == .builtInTrackpad { return speed == nil && !reverseVertical }
        return speed.map { (1...100).contains($0) } == true
    }

    // Match the reciprocal scale used when importing normalized pointer speed.
    // 0.00 and 1.00 correspond to 1200 and 40 counts per inch respectively.
    package var resolutionFixed: Int32? {
        guard let speed, (1...100).contains(speed) else { return nil }
        return Int32((1200.0 * 65536) / (1 + 29 * Double(speed) / 100))
    }
    package var accelerationFixed: Int32 { Int32(min(300, max(0, acceleration)) * 65536 / 100) }
}

package struct PointerRule: Codable, Equatable, Sendable {
    package let device: PointerDevice
    package let name: String
    package let tuning: PointerTuning

    package init(device: PointerDevice, name: String, tuning: PointerTuning) {
        self.device = device
        self.name = name
        self.tuning = tuning
    }

    package static func valid(_ rules: [Self]) -> Bool {
        guard rules.count <= 16, Set(rules.map(\.device)).count == rules.count else { return false }
        return rules.allSatisfy { rule in
            rule.device.valid && rule.tuning.valid(for: rule.device)
                && (1...36).contains(rule.name.count) && rule.name.utf8.count <= 96
                && rule.name.trimmingCharacters(in: .whitespacesAndNewlines) == rule.name
                && rule.name.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0)
                    && !CharacterSet.newlines.contains($0) }
        }
    }
}
