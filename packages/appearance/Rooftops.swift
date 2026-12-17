// sRGB tokens shared by all of the desktop hosts. A selected control
// always has its own foreground, even in the light palette.
extension DesktopTheme {
    package struct Rooftops: Sendable {
        package let line, face, bevel, edge, depth, soft: UInt32
        package let selection, selectedText, header, headerText: UInt32
        package let caution, stop, stopText, quiet: UInt32
        package let selectorShadow, selectorLight: UInt32
    }

    package var rooftops: Rooftops {
        switch self {
        case .storm:
            Rooftops(line: 0xff616b80, face: 0xff424d60, bevel: 0xff9baece, edge: 0xff8695ab,
                     depth: 0xff111929, soft: 0xff344054, selection: colors.blue, selectedText: colors.crust,
                     header: 0xff41495c, headerText: colors.text, caution: 0xfffff4ac, stop: 0xffffa8c6,
                     stopText: 0xff331d2d, quiet: colors.subtle, selectorShadow: 0xff437591, selectorLight: 0xffc6f7ff)
        case .ivory:
            Rooftops(line: 0xff918e7c, face: 0xfff0edda, bevel: 0xfffaf9e9, edge: 0xff726f60,
                     depth: 0xff777566, soft: 0xffd3cfbb, selection: 0xff46453c, selectedText: colors.crust,
                     header: 0xff48473f, headerText: 0xffebe7d2, caution: 0xff7e4f09, stop: 0xff943d2e,
                     stopText: 0xfffffaeb, quiet: 0xff46453d, selectorShadow: 0xff292923, selectorLight: 0xff7a7b68)
        case .mocha:
            Rooftops(line: 0xff62647a, face: 0xff414158, bevel: 0xffa7a7c0, edge: 0xff8787a0,
                     depth: 0xff11111b, soft: 0xff35354a, selection: colors.blue, selectedText: colors.crust,
                     header: 0xff39394f, headerText: colors.text, caution: colors.yellow, stop: colors.red,
                     stopText: 0xff331d2d, quiet: colors.subtle, selectorShadow: 0xff486181, selectorLight: 0xffe1d6ff)
        }
    }
}
