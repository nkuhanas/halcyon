import DesktopCore

// Session-local, owner-only values. No title, URL, document, AX object or
// serialized interchange format is part of this contract. Times are continuous
// monotonic nanoseconds. Frames share the primary display's top-left origin.
package struct PointRect: Hashable, Sendable {
    package let x, y, width, height: Int

    package init(_ x: Int, _ y: Int, _ width: Int, _ height: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    // The adapter rounds edges before subtracting. Bound input before all
    // intersection arithmetic, including on malicious or corrupt fixture data.
    package var valid: Bool {
        let limit = 1 << 23
        return (-limit...limit).contains(x) && (-limit...limit).contains(y)
            && (1...limit).contains(width) && (1...limit).contains(height)
            && x + width <= limit && y + height <= limit
    }

    func intersects(_ other: PointRect) -> Bool {
        x < other.x + other.width && other.x < x + width
            && y < other.y + other.height && other.y < y + height
    }

    func contains(_ other: PointRect) -> Bool {
        x <= other.x && y <= other.y && x + width >= other.x + other.width
            && y + height >= other.y + other.height
    }
}

package enum InventoryIssue: String, Error, Sendable, CaseIterable {
    case permissionDenied, timedOut, unresponsive, unsupported, limitedNotifications, unavailable, malformed
    case missingBirth, processChanged, ambiguousMatch, ambiguousDisplay, missingDisplay
    case notOnScreen, visibilityUnknown, opacityUnknown, transparent, minimized, hidden, unsupportedRole, ownProcess, geometry, mirrored
    case incomplete, truncated, sourceGap, stale, invalidated, sleeping, inactive, disconnected
}

package enum AccessibilityState: String, Sendable {
    case observed, denied, timedOut, unresponsive, unsupported, unavailable, truncated
}

// "paired" is a unique correlation in this cut. No public AX ↔ CG binding
// guarantees authority to write, or continuity across a missed lifetime.
package enum WindowMatch: String, Hashable, Sendable {
    case paired, metadataOnly, accessibilityOnly, ambiguous
}

package enum ObservedRole: String, Sendable {
    case standard, dialog, sheet, other, unknown
}

package struct ProcessIdentity: Hashable, Sendable {
    package let pid: Int32
    package let birth: UInt64

    package init(pid: Int32, birth: UInt64) {
        self.pid = pid
        self.birth = birth
    }
}

package struct ObservedApplication: Equatable, Sendable {
    package let id: ProcessIdentity
    package let name: String
    package let accessibility: AccessibilityState
    package let hidden, frontmost: Bool?
}

package struct ObservedDisplay: Equatable, Sendable {
    package let id: DisplayID
    package let number: UInt32
    package let frame, usable: PointRect
    package let builtIn, main: Bool
    package let scale, notch: Int
}

package struct ObservedWindow: Equatable, Sendable {
    package let id: WindowID
    package let number: UInt32?
    package let app: ProcessIdentity
    package let frame: PointRect?
    package let display: DisplayID?
    package let match: WindowMatch
    package let role: ObservedRole
    package let onScreen, minimized, hidden, focused: Bool?
    package let issues: [InventoryIssue]

    fileprivate func invalidated(_ reason: InventoryIssue) -> Self {
        guard !issues.contains(reason) else { return self }
        return ObservedWindow(
            id: id, number: number, app: app, frame: frame, display: display,
            match: match, role: role, onScreen: onScreen, minimized: minimized,
            hidden: hidden, focused: focused, issues: issues + [reason])
    }

    // Hypothetical placement only. The receiver separately checks the cut's
    // freshness and generation. A missing AX entitlement cannot create rights.
    package var eligible: Bool {
        (match == .paired || match == .metadataOnly) && issues.isEmpty
            && app.birth != 0 && number != nil && display != nil && frame?.valid == true
            && onScreen == true && hidden != true && minimized != true
    }
}

package struct InventorySnapshot: Equatable, Sendable {
    package let session: SessionID
    package let stamp: Stamp
    package let revision, topology: UInt64
    package let sampledAt, ttl: Tick
    package let quality: Quality
    package let issues: [InventoryIssue]
    package let displays: [ObservedDisplay]
    package let applications: [ObservedApplication]
    package let windows: [ObservedWindow]
    package var completeMembership: Bool { false }

    // A coherent subset is useful even when some apps are inaccessible.
    // The policy ledger never learns a workspace from a visible display.
    package var coherent: Bool { quality == .verified || quality == .partial }

    package func isCurrent(at now: Tick) -> Bool {
        coherent && sampledAt <= now && now - sampledAt < ttl
    }

    package func aged(at now: Tick) -> Self {
        guard coherent, !isCurrent(at: now) else { return self }
        return invalidated(.stale)
    }

    func invalidated(_ reason: InventoryIssue, revision: UInt64? = nil) -> Self {
        let reasons = issues.contains(reason) ? issues : issues + [reason]
        return InventorySnapshot(
            session: session, stamp: stamp, revision: revision ?? self.revision, topology: topology,
            sampledAt: sampledAt, ttl: ttl, quality: .stale, issues: reasons,
            displays: displays, applications: applications, windows: windows.map { $0.invalidated(reason) })
    }
}

package enum RailModule: String, Sendable, CaseIterable {
    case cpu, memory, gpu, disk, volume, network, vpn, clock, battery, sleep, workspaces
}

package struct MetricReading: Equatable, Sendable {
    package let module: RailModule
    package let value, detail: String
    package let quality: Quality
    package let sampledAt: Tick?
    package let ttl: Tick

    package init(
        module: RailModule, value: String, detail: String, quality: Quality, sampledAt: Tick?, ttl: Tick
    ) {
        self.module = module
        self.value = value
        self.detail = detail
        self.quality = quality
        self.sampledAt = sampledAt
        self.ttl = ttl
    }
}

package struct DesktopObservation: Equatable, Sendable {
    package let inventory: InventorySnapshot
    package let metrics: [MetricReading]
    package let now: Tick

    package init(inventory: InventorySnapshot, metrics: [MetricReading], now: Tick) {
        self.inventory = inventory.aged(at: now)
        self.metrics = metrics
        self.now = now
    }
}
