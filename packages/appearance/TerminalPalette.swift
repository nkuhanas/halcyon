extension DesktopTheme {
    /// Loads this theme into a terminal: its background, text, cursor and 16 colours. Programs in it that use those colours
    /// follow, on other machines too. `surface` takes black's place and `text` white's, in light themes as well.
    package var terminalPalette: String {
        let c = colors
        let bright = [c.dim, c.red, c.green, c.yellow, c.blue, c.maroon, c.lavender, c.text]
        let normal = [c.occupied, c.red, c.green, c.yellow, c.blue, c.maroon, c.lavender, c.subtle]
        let named = [(10, c.text), (11, c.base), (12, c.blue)]
        return (named.map { "\($0.0);\(Self.hex($0.1))" } + (normal + bright).enumerated().map { "4;\($0.offset);\(Self.hex($0.element))" })
            .map { "\u{1b}]\($0)\u{1b}\\" }.joined()
    }

    /// Gives a terminal its own colours back.
    package static let terminalReset = ["104", "110", "111", "112"].map { "\u{1b}]\($0)\u{1b}\\" }.joined()

    private static func hex(_ colour: UInt32) -> String {
        let digits = String(colour & 0xff_ffff, radix: 16)
        return "#" + String(repeating: "0", count: 6 - digits.count) + digits
    }
}
