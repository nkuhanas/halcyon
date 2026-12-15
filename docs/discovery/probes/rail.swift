// AppKit estimate of text plus padding. No windows, live labels, capture or input.
import AppKit

_ = NSApplication.shared.setActivationPolicy(.prohibited)
func width(_ label: String, semibold: Bool = false, size: CGFloat = 13, padding: CGFloat = 24) -> Int {
    let name = semibold ? "JetBrainsMonoNF-SemiBold" : "JetBrainsMonoNF-Medium"
    guard let font = NSFont(name: name, size: size) else { fatalError("Reference font unavailable") }
    return Int(ceil((label as NSString).size(withAttributes: [.font: font]).width + padding))
}
func left(_ labels: [String]) -> Int {
    labels.map { width($0) }.reduce(8, +) + width("\u{f023}", semibold: true, size: 14)
}
func right(first: Int, clock: String = "Mon Dec 14  04:15 PM") -> Int {
    let workspaces = (first..<(first + 10)).map { width(String($0), semibold: true, padding: 16) }
    return 16 + workspaces.reduce(0, +) + width(clock)
        + width("100W \u{f140b} 100%") + width("☾", semibold: true, size: 15)
}

let typical = left(["CPU 14%", "RAM 9.5G 59%", "GPU 17%", "DISK 168G 65%", "VOL 42%", "ETH"])
let expanded = left(["CPU 100%", "RAM 16.0G 100%", "GPU 100%", "DISK 123G 100%", "VOL 100%",
                     "WIFI " + String(repeating: "W", count: 32)])
let compact = left(["CPU 100%", "RAM 100%", "GPU 100%", "DISK 100%", "VOL 100%", "WIFI"])
let first = right(first: 1)
let second = right(first: 11)
let shortDate = right(first: 11, clock: "Mon 04:15 PM")
print("left typical", typical, "expanded", expanded, "compact", compact, "right banks", first, second, "second short", shortDate)
for screen in NSScreen.screens {
    let l = Int(screen.auxiliaryTopLeftArea?.width ?? screen.frame.width / 2)
    let r = Int(screen.auxiliaryTopRightArea?.width ?? screen.frame.width / 2)
    print("screen", Int(screen.frame.width), "budgets", l, r, "remaining left", l - typical,
          l - expanded, l - compact, "remaining right", r - first, r - second, r - shortDate)
}
