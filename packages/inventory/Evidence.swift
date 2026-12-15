import DesktopCore

// A full sweep, bracketed by the source's listener counter. No records can
// carry native objects. Each surface has its own bounded collection policy.
package struct DisplayEvidence: Equatable, Sendable {
    package let attachment: UInt64
    package let number: UInt32
    package let frame, usable: PointRect
    package let builtIn, main: Bool
    package let scale, notch: Int
    package let mirrored: Bool

    package init(
        attachment: UInt64, number: UInt32, frame: PointRect, usable: PointRect,
        builtIn: Bool, main: Bool, scale: Int, notch: Int, mirrored: Bool = false
    ) {
        self.attachment = attachment
        self.number = number
        self.frame = frame
        self.usable = usable
        self.builtIn = builtIn
        self.main = main
        self.scale = scale
        self.notch = notch
        self.mirrored = mirrored
    }

    var valid: Bool {
        attachment != 0 && number != 0 && frame.valid && usable.valid && frame.contains(usable)
            && (1...8).contains(scale) && (0...frame.width).contains(notch)
    }
}

extension ObservedApplication {
    package init(
        process: ProcessIdentity, name: String, access: AccessibilityState, hidden: Bool? = nil, frontmost: Bool? = nil
    ) {
        let bounded = String(name.unicodeScalars.prefix(80))
        self.init(id: process, name: bounded, accessibility: access, hidden: hidden, frontmost: frontmost)
    }
}

package struct ServerWindow: Equatable, Sendable {
    package let number: UInt32
    package let pid: Int32
    package let frame: PointRect?
    package let onScreen: Bool?
    package let transparent: Bool?

    package init(number: UInt32, pid: Int32, frame: PointRect?, onScreen: Bool?, transparent: Bool? = false) {
        self.number = number
        self.pid = pid
        self.frame = frame
        self.onScreen = onScreen
        self.transparent = transparent
    }
}

package struct AccessWindow: Equatable, Sendable {
    // A private, non-recycled surrogate for a retained AX element. It is
    // never interpreted as a CG window number, even if the values coincide.
    package let token: UInt64
    package let pid: Int32
    package let frame: PointRect?
    package let role: ObservedRole
    package let minimized: Bool?
    package var focused: Bool?

    package init(
        token: UInt64, pid: Int32, frame: PointRect?, role: ObservedRole = .standard,
        minimized: Bool? = nil, focused: Bool? = nil
    ) {
        self.token = token
        self.pid = pid
        self.frame = frame
        self.role = role
        self.minimized = minimized
        self.focused = focused
    }
}

package struct InventoryEvidence: Equatable, Sendable {
    package static let maxDisplays = 32
    package static let maxApplications = 256
    package static let maxWindows = 2048
    package static let maxAXPerApp = 128

    package var sampledAt: Tick
    package var displays: [DisplayEvidence]
    package var applications: [ObservedApplication]
    package var server: [ServerWindow]
    package var access: [AccessWindow]
    package var issues: [InventoryIssue]

    package init(
        sampledAt: Tick, displays: [DisplayEvidence], applications: [ObservedApplication],
        server: [ServerWindow], access: [AccessWindow], issues: [InventoryIssue] = []
    ) {
        self.sampledAt = sampledAt
        self.displays = displays
        self.applications = applications
        self.server = server
        self.access = access
        self.issues = issues
    }

    var bounded: Bool {
        guard displays.count <= Self.maxDisplays, applications.count <= Self.maxApplications,
            server.count <= Self.maxWindows, access.count <= Self.maxWindows,
            issues.count <= InventoryIssue.allCases.count else { return false }
        if access.count > Self.maxAXPerApp {
            var perApplication: [Int32: Int] = [:]
            for row in access {
                perApplication[row.pid, default: 0] += 1
                if perApplication[row.pid, default: 0] > Self.maxAXPerApp { return false }
            }
        }
        return true
    }
}
