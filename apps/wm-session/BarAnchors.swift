import ApplicationServices
import Darwin
import Foundation
import OwnerDesktop

// The login rail remains up, including all meters and popovers. Locate its
// own workspace group so a temporary nonactivating view can cover just those
// stale controls. No desktop injection, publication forgery or bar restart.
struct BarAnchor: Equatable, Sendable {
    let bounds: Rect
    let slots: [Int]

    static func locate(_ displays: DisplayCut, _ cut: ServerCut) -> [UInt64: Self] {
        let sizes = displays.screens.map(\.bounds)
        let candidates = Set(cut.rows.values.filter { row in
            row.onScreen && row.layer > 0 && row.frame.height == 34 &&
            sizes.contains { $0.x == row.frame.x && $0.y == row.frame.y && $0.width == row.frame.width }
        }.map(\.pid))
        guard candidates.count <= 8 else { return [:] }
        var result: [UInt64: Self] = [:]
        for pid in candidates {
            guard let life = try? Lifetime(pid), let path = try? life.executable(),
                  path.hasPrefix(NSHomeDirectory() + "/Library/Application Support/Halcyon/Bar/releases/"),
                  path.hasSuffix("/halcyon-bar") else { continue }
            let app = AXUIElementCreateApplication(pid)
            guard AXUIElementSetMessagingTimeout(app, 0.05) == .success,
                  let windows = NativeWindow.value(app, kAXWindowsAttribute) as? [AXUIElement],
                  windows.count <= 16 else { continue }
            for window in windows {
                guard let outer = NativeWindow.frame(window), outer.height == 34,
                      let screen = displays.screens.first(where: {
                          $0.bounds.x == outer.x && $0.bounds.y == outer.y && $0.bounds.width == outer.width
                      }), let children = NativeWindow.value(window, kAXChildrenAttribute) as? [AXUIElement],
                      children.count == 1, let group = children.first,
                      NativeWindow.value(group, kAXDescriptionAttribute) as? String == "Halcyon status bar",
                      let icons = NativeWindow.value(group, kAXChildrenAttribute) as? [AXUIElement],
                      icons.count <= 64 else { continue }
                let slots: [(Int, Rect)] = icons.compactMap { item in
                    guard let label = NativeWindow.value(item, kAXDescriptionAttribute) as? String,
                          let first = label.split(separator: " ", maxSplits: 1).first, let n = Int(first),
                          (1...20).contains(n), label.hasPrefix("\(n) · Workspace \(n) · "),
                          let box = NativeWindow.frame(item), box.y == outer.y, box.height == 34 else { return nil }
                    return (n, box)
                }.sorted { $0.1.x < $1.1.x }
                let ordered = slots.map(\.0)
                let expected = (1...20).filter { displays.screens[displays.destination($0) - 1] == screen }
                guard ordered == expected, let low = slots.first?.1, let high = slots.last?.1,
                      low.x >= outer.x + 3, high.right <= outer.right - 3,
                      zip(slots, slots.dropFirst()).allSatisfy({ (0...4).contains($1.1.x - $0.1.right) }),
                      life.current else { continue }
                let area = Rect(low.x - 3, outer.y, high.right - low.x + 6, 34)
                result[screen.panel.number] = Self(bounds: area, slots: ordered)
            }
        }
        return result
    }
}
