import AppKit
import HalcyonUI
import CaptureMedia
import CaptureUI

extension NSScreen {
    var captureSurface: Surface? {
        guard let id = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32,
              id != 0, CGDisplayIsInMirrorSet(id) == 0, CGDisplayIsActive(id) != 0 else { return nil }
        return Surface(id: id, frame: frame, scale: backingScaleFactor)
    }

    var anchor: IslandAnchor {
        IslandAnchor(screen: frame, inset: safeAreaInsets.top,
                     left: auxiliaryTopLeftArea, right: auxiliaryTopRightArea)
    }
}

struct DesktopCut: Equatable {
    let screens: [Surface]
    var primaryTop: CGFloat { screens[0].frame.maxY }

    @MainActor
    init() throws {
        let all = NSScreen.screens
        screens = all.compactMap(\.captureSurface)
        guard (1...32).contains(all.count), screens.count == all.count,
              let primary = screens.first, CGDisplayIsMain(primary.id) != 0,
              Set(screens.map(\.id)).count == screens.count else { throw CaptureIssue.changed }
        for screen in screens {
            guard bounds(screen) == CGDisplayBounds(screen.id) else { throw CaptureIssue.changed }
        }
    }

    func bounds(_ screen: Surface) -> CGRect {
        CGRect(x: screen.frame.minX, y: primaryTop - screen.frame.maxY,
               width: screen.frame.width, height: screen.frame.height)
    }
}

/// Only a window explicitly chosen in Space mode. A hit is never resolved by
/// an app name or title. Withhold on a changed front window, bounds or owner.
extension WindowPick {
    static func at(_ point: CGPoint) -> Self? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                    kCGNullWindowID) as? [[CFString: Any]] else { return nil }
        return choose(at: point, in: list, ignoring: getpid()) { pid, layer in
            let app = NSRunningApplication(processIdentifier: pid)
            return (app?.bundleIdentifier, layer == .floating && WorkspaceClient.accepts(app))
        }
    }

    var current: Bool { Self.at(point) == self }
}

struct RequestedArea {
    let screen: Surface
    let plan: FramePlan
    let window: WindowPick?
    let audio: Bool
}
