// Positions use the macOS virtual-key table. Never translate via a keyboard
// layout or use characters, Unicode event data or a typed-text buffer.
package struct PhysicalKey: Hashable, Sendable, Codable {
    package let code: UInt16

    package init(code: UInt16) { self.code = code }

    package init?(_ name: String) {
        guard let key = Self.names[name] else { return nil }
        self = key
    }

    package init(from decoder: Decoder) throws {
        let name = try decoder.singleValueContainer().decode(String.self)
        guard let key = Self(name) else { throw KeyIssue.position }
        self = key
    }

    package func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        try value.encode(name)
    }

    package static let escape = Self(code: 53)
    package static let caps = Self(code: 57)
    package static let fn = Self(code: 63)
    package static let f18 = Self(code: 79)
    package static let f19 = Self(code: 80)
    package static let printScreen = Self(code: 0x100)
    package static let media = Self(code: 0x101)
    package static let any = Self(code: 0x102)

    package static func button(_ n: UInt16) -> Self { Self(code: 0x110 + min(n, 6)) }
    package var isButton: Bool { (0x111...0x115).contains(code) }
    package var ordinary: Bool { code < 128 && self != .caps && modifier.isEmpty }

    package var modifier: KeyFlags {
        switch code {
        case 54: .rightCommand
        case 55: .leftCommand
        case 56: .leftShift
        case 58: .leftOption
        case 59: .leftControl
        case 60: .rightShift
        case 61: .rightOption
        case 62: .rightControl
        case 63: .fn
        default: []
        }
    }

    private static let positions: [String] = [
        "a", "s", "d", "f", "h", "g", "z", "x", "c", "v", "iso", "b", "q", "w", "e", "r",
        "y", "t", "1", "2", "3", "4", "6", "5", "equal", "9", "7", "minus", "8", "0", "rightBracket", "o",
        "u", "leftBracket", "i", "p", "return", "l", "j", "quote", "k", "semicolon", "backslash", "comma",
        "slash", "n", "m", "period", "tab", "space", "grave", "backspace", "", "escape", "rightCommand",
        "leftCommand", "leftShift", "caps", "leftOption", "leftControl", "rightShift", "rightOption", "rightControl", "fn",
        "f17", "padDot", "", "padMultiply", "", "padPlus", "", "clear", "", "", "", "padSlash",
        "padEnter", "", "padMinus", "f18", "f19", "padEqual", "pad0", "pad1", "pad2", "pad3", "pad4",
        "pad5", "pad6", "pad7", "f20", "pad8", "pad9", "", "", "",
        "f5", "f6", "f7", "f3", "f8", "f9", "", "f11", "", "f13", "f16", "f14",
        "", "f10", "", "f12", "", "f15", "help", "home", "pageUp", "delete", "f4", "end",
        "f2", "pageDown", "f1", "left", "right", "down", "up", ""
    ]
    private static let names: [String: Self] = {
        var result: [String: Self] = ["print": .printScreen, "media": .media, "*": .any]
        for (n, name) in positions.enumerated() where !name.isEmpty { result[name] = Self(code: UInt16(n)) }
        for index in UInt16(1)...5 { result["button\(index)"] = .button(index) }
        return result
    }()

    package var name: String {
        switch self {
        case .printScreen: "print"
        case .media: "media"
        case .any: "*"
        case _ where isButton: "button\(code - 0x110)"
        case _ where code < Self.positions.count: Self.positions[Int(code)]
        default: ""
        }
    }
}

package struct KeyFlags: OptionSet, Hashable, Sendable {
    package let rawValue: UInt16
    package init(rawValue: UInt16) { self.rawValue = rawValue }

    package static let leftShift = Self(rawValue: 1)
    package static let rightShift = Self(rawValue: 2)
    package static let leftControl = Self(rawValue: 4)
    package static let rightControl = Self(rawValue: 8)
    package static let leftOption = Self(rawValue: 16)
    package static let rightOption = Self(rawValue: 32)
    package static let leftCommand = Self(rawValue: 64)
    package static let rightCommand = Self(rawValue: 128)
    package static let fn = Self(rawValue: 256)
    package static let shifts: Self = [.leftShift, .rightShift]
    package static let options: Self = [.leftOption, .rightOption]
    static let all = Self(rawValue: 511)
}

package enum KeyModifier: String, Codable, Sendable, CaseIterable {
    case leftShift, rightShift, leftControl, rightControl, leftOption, rightOption, leftCommand, rightCommand, fn
    case shift, option, control, command, any

    var flags: KeyFlags {
        switch self {
        case .shift: .shifts
        case .option: .options
        case .control: [.leftControl, .rightControl]
        case .command: [.leftCommand, .rightCommand]
        case .any: .all
        default: PhysicalKey(rawValue)?.modifier ?? []
        }
    }
}

package struct KeyDevice: Codable, Hashable, Sendable {
    package let vendor, product: UInt16
    package init(vendor: UInt16, product: UInt16) { self.vendor = vendor; self.product = product }
}
