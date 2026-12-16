import AppKit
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
struct WindowPick: Equatable {
    let id: CGWindowID
    let pid: pid_t
    let frame: CGRect
    let point: CGPoint

    static func at(_ point: CGPoint) -> Self? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                    kCGNullWindowID) as? [[CFString: Any]] else { return nil }
        for row in list {
            guard let pid = row[kCGWindowOwnerPID] as? pid_t, pid != getpid(),
                  let level = row[kCGWindowLayer] as? Int, level == 0,
                  let id = row[kCGWindowNumber] as? CGWindowID,
                  let raw = row[kCGWindowBounds] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: raw),
                  frame.contains(point), (row[kCGWindowAlpha] as? Double ?? 0) > 0 else { continue }
            guard frame.width >= 16, frame.height >= 16 else { return nil }
            return Self(id: id, pid: pid, frame: frame, point: point)
        }
        return nil
    }

    func matches(_ other: Self) -> Bool {
        id == other.id && pid == other.pid && frame == other.frame
    }

    var current: Bool { Self.at(point) == self }
}

struct RequestedArea {
    let screen: Surface
    let plan: FramePlan
    let window: WindowPick?
    let audio: Bool
}

/// Panels can accept Esc while the selection is up. A receipt or a recording
/// timer cannot become key and never activates another application.
final class CapturePanel: NSPanel {
    private let keyboard: Bool
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    override var canBecomeMain: Bool { false }
    override var canBecomeKey: Bool { keyboard }

    init(_ view: NSView, keyboard: Bool) {
        self.keyboard = keyboard
        super.init(contentRect: view.bounds, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        animationBehavior = .none
        isRestorable = false
        isExcludedFromWindowsMenu = true
        isReleasedWhenClosed = false
        level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue + 2)
        isOpaque = false
        backgroundColor = .clear
        isMovable = false
        hidesOnDeactivate = false
        isFloatingPanel = true
        acceptsMouseMovedEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        contentView = view
    }
}
