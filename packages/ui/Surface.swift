import AppKit

/// Window input policy belongs to the host. A child component cannot grant
/// itself key status, activate the application, or change desktops.
package enum SurfaceRole: Sendable {
    case rail, popover, notice, transient, prompt, selection, decoration

    package var acceptsKeys: Bool { self == .selection || self == .prompt }
    package var ignoresPointer: Bool { self == .notice || self == .decoration }
    package var overlaysFullScreen: Bool { self == .selection || self == .prompt || self == .transient }
}

@MainActor
package final class SurfacePanel: NSPanel {
    package let role: SurfaceRole

    override package var canBecomeMain: Bool { false }
    override package var canBecomeKey: Bool { role.acceptsKeys }

    // Rails and selectors own their geometry, including areas above the
    // visible AppKit frame. Other surfaces use the placement rules below.
    override package func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    package init(frame: CGRect, role: SurfaceRole) {
        self.role = role
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        animationBehavior = .none
        isRestorable = false
        isExcludedFromWindowsMenu = true
        isReleasedWhenClosed = false
        switch role {
        case .decoration: level = .normal
        case .rail: level = .floating
        case .popover: level = .init(rawValue: NSWindow.Level.floating.rawValue + 1)
        case .notice: level = .init(rawValue: NSWindow.Level.floating.rawValue + 2)
        case .transient, .prompt, .selection: level = .init(rawValue: NSWindow.Level.popUpMenu.rawValue + 2)
        }
        isOpaque = false
        backgroundColor = .clear
        isMovable = false
        hidesOnDeactivate = false
        isFloatingPanel = role != .decoration
        becomesKeyOnlyIfNeeded = !role.acceptsKeys
        acceptsMouseMovedEvents = !role.ignoresPointer
        // Arm rails/popovers only after their view and owner are ready.
        ignoresMouseEvents = role.ignoresPointer || role == .rail || role == .popover
        hasShadow = role != .rail && role != .selection && role != .decoration
        if role == .decoration {
            collectionBehavior = [.transient, .ignoresCycle, .fullScreenNone]
            setAccessibilityElement(false)
        } else {
            collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle,
                                  role.overlaysFullScreen ? .fullScreenAuxiliary : .fullScreenNone]
        }
        setFrame(frame, display: false)
    }

    package convenience init(_ view: NSView, role: SurfaceRole) {
        self.init(frame: view.bounds, role: role)
        contentView = view
    }
}

/// Coordinates are AppKit points, global and y-up. Never move a presentation
/// to another display to make it fit. Planners can withhold impossible frames.
package enum SurfacePlacement {
    package static func belowRail(_ rail: CGRect, in screen: CGRect, size: CGSize, trailing: CGFloat = 12) -> CGRect? {
        guard rail.intersects(screen), size.width > 0, size.height > 0,
              size.width + 16 <= screen.width, size.height + 14 <= rail.minY - screen.minY else { return nil }
        let x = min(screen.maxX - 8 - size.width, max(screen.minX + 8, rail.maxX - trailing - size.width))
        return CGRect(x: x.rounded(), y: rail.minY - size.height - 7, width: size.width, height: size.height)
    }
}
