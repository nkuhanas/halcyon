import Foundation

/// A shared sRGB palette. Keep semantic choices in the view model and
/// resolve them only at paint time. No system appearance or app overrides.
package enum DesktopTheme: String, CaseIterable, Sendable {
    case storm = "poimandres-storm"
    case mocha = "catppuccin-mocha"

    package static let standard: Self = .storm
    package static let domain = "io.halcyon.appearance"
    package static let preference = "theme"

    package static func decode(_ identifier: String?) -> Self {
        identifier.flatMap(Self.init(rawValue:)) ?? standard
    }

    package static var selected: Self {
        decode(UserDefaults(suiteName: domain)?.string(forKey: preference))
    }

    // Changing the configured base palette starts a fresh choice for that
    // profile. Other profiles never read or overwrite this preference.
    package static func preferenceKey(profile: String, base: String) -> String {
        preference + "." + profile + "." + base
    }

    package var name: String {
        switch self {
        case .storm: "Poimandres Storm"
        case .mocha: "Catppuccin Mocha"
        }
    }

    // Inherit only the rail's two translucent layers. Panels draw
    // these same tones opaque, independent of the desktop underneath.
    package var colors: Colors {
        switch self {
        case .storm:
            Colors(base: 0xe0252b37, pill: 0xb8202430, crust: 0xff202430, occupied: 0xff404350,
                   text: 0xffe4f0fb, subtle: 0xffa6accd, dim: 0xff868cad,
                   blue: 0xff89ddff, lavender: 0xffadd7ff, yellow: 0xfffffac2, green: 0xff5de4c7,
                   red: 0xfff087bd, peach: 0xffadd7ff, maroon: 0xffd0679d,
                   track: 0xff404350, dangerFill: 0xff493347, visible: 0xff5de4c7,
                   action: 0xff356584, hover: 0xff427596, selection: 0xff294960, proposal: 0xff373e58)
        case .mocha:
            Colors(base: 0xe01e1e2e, pill: 0xb8181825, crust: 0xff11111b, occupied: 0xff45475a,
                   text: 0xffcdd6f4, subtle: 0xffa6adc8, dim: 0xff6c7086,
                   blue: 0xff89b4fa, lavender: 0xffb4befe, yellow: 0xfff9e2af, green: 0xffa6e3a1,
                   red: 0xfff38ba8, peach: 0xfffab387, maroon: 0xffeba0ac,
                   track: 0xff36384c, dangerFill: 0xff562f46, visible: 0xffb4befe,
                   action: 0xff495b98, hover: 0xff5a6cac, selection: 0xff303855, proposal: 0xff413960)
        }
    }

    // Diagonal active-window accents in sRGB. No inactive tint.
    package var focusOutline: (start: UInt32, end: UInt32) {
        switch self {
        case .storm: (colors.blue, colors.green)
        case .mocha: (colors.blue, 0xffcba6f7)
        }
    }

    package struct Colors: Sendable {
        package let base, pill, crust, occupied, text, subtle, dim: UInt32
        package let blue, lavender, yellow, green, red, peach, maroon: UInt32
        package let track, dangerFill, visible: UInt32
        package let action, hover, selection, proposal: UInt32
    }
}
