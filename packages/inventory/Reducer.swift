import DesktopCore

// Within an epoch retain *only* identities from the immediately preceding
// coherent sweep. Absence breaks continuity. Geometry and display assignment
// do not participate in a window key.
private struct WindowKey: Hashable {
    let process: ProcessIdentity
    let number: UInt32?
    let token: UInt64?
    let match: WindowMatch
}

private struct FrameKey: Hashable {
    let pid: Int32
    let frame: PointRect
}

private struct Attachment: Hashable {
    let token: UInt64
    let builtIn: Bool
}

package struct InventoryReducer: Sendable {
    package static let freshness: Tick = 6_000_000_000
    package private(set) var snapshot: InventorySnapshot
    private var windows: [WindowKey: WindowID] = [:]
    private var displays: [Attachment: DisplayID] = [:]
    private var lastDisplay: UInt64 = 0
    private var lastWindow: UInt64 = 0

    package init(session: SessionID, epoch: UInt64 = 1) {
        snapshot = InventorySnapshot(
            session: session, stamp: Stamp(epoch: epoch, sequence: 0), revision: 0, topology: 0,
            sampledAt: 0, ttl: Self.freshness, quality: .unavailable, issues: [.unavailable],
            displays: [], applications: [], windows: [])
    }

    package var next: Stamp? {
        guard snapshot.stamp.sequence < .max, snapshot.stamp.epoch > 0 else { return nil }
        return Stamp(epoch: snapshot.stamp.epoch, sequence: snapshot.stamp.sequence + 1)
    }

    // All real sweeps are complete replacement seeds. A lost source interval
    // requires the next one to name the new epoch, even if aliases look equal.
    package mutating func gap(_ reason: InventoryIssue = .sourceGap) {
        let old = snapshot
        windows.removeAll()
        displays.removeAll()
        lastDisplay = 0
        lastWindow = 0
        let epoch = old.stamp.epoch == .max ? 0 : old.stamp.epoch + 1
        snapshot = InventorySnapshot(
            session: old.session, stamp: Stamp(epoch: epoch, sequence: 0),
            revision: old.revision + 1, topology: old.topology + 1,
            sampledAt: old.sampledAt, ttl: Self.freshness, quality: .unavailable, issues: [reason],
            displays: [], applications: [], windows: [])
    }

    // Ordinary notification hints temporarily withdraw eligibility without
    // claiming a source gap. On expiry even equal aliases require new IDs.
    package mutating func invalidate(_ reason: InventoryIssue = .invalidated, process: Int32? = nil) {
        if reason != .invalidated {
            windows.removeAll()
            displays.removeAll()
        } else if let process {
            windows = windows.filter { $0.key.process.pid != process }
        }
        if !snapshot.coherent && snapshot.issues.contains(reason) { return }
        snapshot = snapshot.invalidated(reason, revision: snapshot.revision + 1)
    }

    @discardableResult
    package mutating func commit(_ evidence: InventoryEvidence, stamp: Stamp, at now: Tick) -> Bool {
        let old = snapshot
        guard stamp.epoch == old.stamp.epoch, stamp.sequence > old.stamp.sequence else { return false }
        guard next == stamp else { gap(); return false }
        guard evidence.bounded else { gap(.truncated); return false }
        guard evidence.sampledAt <= now, evidence.sampledAt >= old.sampledAt,
            now - evidence.sampledAt < Self.freshness
        else { gap(.stale); return false }
        if let fault = evidence.issues.first(where: { !Self.permitsSubset($0) }) {
            gap(fault)
            return false
        }
        guard !evidence.displays.isEmpty else { gap(evidence.issues.first ?? .missingDisplay); return false }
        guard evidence.displays.allSatisfy(\.valid),
            evidence.displays.lazy.filter(\.main).count == 1,
            Set(evidence.displays.map(\.attachment)).count == evidence.displays.count,
            Set(evidence.displays.map(\.number)).count == evidence.displays.count
        else { gap(.ambiguousDisplay); return false }
        guard !evidence.displays.contains(where: \.mirrored) else { gap(.mirrored); return false }
        guard evidence.applications.allSatisfy({ $0.id.pid > 0 }),
            Set(evidence.applications.map(\.id.pid)).count == evidence.applications.count
        else { gap(.processChanged); return false }
        if now - old.sampledAt >= Self.freshness {
            windows.removeAll()
            displays.removeAll()
        }
        let panels = bind(evidence.displays, to: stamp)
        let applications = evidence.applications.sorted { $0.id.pid < $1.id.pid }
        let rows = reconcile(evidence, panels, stamp)
        var problems = Set(evidence.issues)
        for app in applications {
            switch app.accessibility {
            case .observed: break
            case .denied: problems.insert(.permissionDenied)
            case .unsupported: problems.insert(.unsupported)
            case .unresponsive: problems.insert(.unresponsive)
            case .timedOut: problems.insert(.timedOut)
            case .unavailable: problems.insert(.unavailable)
            case .truncated: problems.insert(.truncated)
            }
            if app.id.birth == 0 { problems.insert(.missingBirth) }
        }
        if rows.contains(where: { $0.match == .ambiguous }) { problems.insert(.ambiguousMatch) }
        if rows.contains(where: { $0.match != .paired || !$0.issues.isEmpty }) { problems.insert(.incomplete) }
        let issues = InventoryIssue.allCases.filter { problems.contains($0) }
        let quality: Quality = issues.isEmpty ? .verified : .partial
        let changedPanels = old.displays != panels
        let changed = changedPanels || old.quality != quality || old.issues != issues
            || old.windows != rows || old.applications != applications
        snapshot = InventorySnapshot(
            session: old.session, stamp: stamp,
            revision: changed ? old.revision + 1 : old.revision,
            topology: changedPanels ? old.topology + 1 : old.topology,
            sampledAt: evidence.sampledAt, ttl: Self.freshness, quality: quality, issues: issues,
            displays: panels, applications: applications, windows: rows)
        return true
    }

    private static func permitsSubset(_ issue: InventoryIssue) -> Bool {
        switch issue {
        case .incomplete, .permissionDenied, .unsupported, .limitedNotifications,
             .unavailable, .unresponsive, .timedOut, .missingBirth:
            true
        default:
            false
        }
    }

    private mutating func bind(_ input: [DisplayEvidence], to stamp: Stamp) -> [ObservedDisplay] {
        var result: [ObservedDisplay] = []
        var attached: [Attachment: DisplayID] = [:]
        for panel in input.sorted(by: { $0.number < $1.number }) {
            let key = Attachment(token: panel.attachment, builtIn: panel.builtIn)
            let id: DisplayID
            if let existing = displays[key] {
                id = existing
            } else {
                lastDisplay += 1
                id = DisplayID(session: snapshot.session, epoch: stamp.epoch, generation: lastDisplay)
            }
            attached[key] = id
            result.append(ObservedDisplay(
                id: id, number: panel.number, frame: panel.frame, usable: panel.usable,
                builtIn: panel.builtIn, main: panel.main, scale: panel.scale, notch: panel.notch))
        }
        displays = attached
        return result
    }

    private mutating func reconcile(
        _ input: InventoryEvidence, _ screens: [ObservedDisplay], _ stamp: Stamp
    ) -> [ObservedWindow] {
        let apps = Dictionary(uniqueKeysWithValues: input.applications.map { ($0.id.pid, $0) })
        var numbered = Set<UInt32>()
        var duplicates = Set<UInt32>()
        var counts: [FrameKey: Int] = [:]
        for row in input.server {
            if !numbered.insert(row.number).inserted { duplicates.insert(row.number) }
            if let frame = row.frame { counts[FrameKey(pid: row.pid, frame: frame), default: 0] += 1 }
        }
        var tokens = Set<UInt64>()
        var recycled = Set<UInt64>()
        var candidates: [FrameKey: [AccessWindow]] = [:]
        for row in input.access {
            if !tokens.insert(row.token).inserted { recycled.insert(row.token) }
            if let frame = row.frame { candidates[FrameKey(pid: row.pid, frame: frame), default: []].append(row) }
        }

        var current: [WindowKey: WindowID] = [:]
        var result: [ObservedWindow] = []
        result.reserveCapacity(input.server.count)
        func append(_ pid: Int32, _ server: ServerWindow?, _ ax: AccessWindow?, _ match: WindowMatch) {
            let app = apps[pid]
            let process = app?.id ?? ProcessIdentity(pid: pid, birth: 0)
            var issues: [InventoryIssue] = []
            if match == .ambiguous { issues.append(.ambiguousMatch) }
            if pid <= 0 || process.birth == 0 { issues.append(.missingBirth) }
            if server?.onScreen == false { issues.append(.notOnScreen) }
            if server?.onScreen == nil { issues.append(.visibilityUnknown) }
            if let server, server.transparent == nil { issues.append(.opacityUnknown) }
            if server?.transparent == true { issues.append(.transparent) }
            if app?.hidden == true { issues.append(.hidden) }
            if ax?.minimized == true { issues.append(.minimized) }
            if let ax, ax.role != .standard { issues.append(.unsupportedRole) }
            if match == .metadataOnly, app?.accessibility == .observed { issues.append(.ambiguousMatch) }
            if match == .paired, app?.accessibility != .observed { issues.append(.ambiguousMatch) }
            let frame = server?.frame ?? ax?.frame
            var display: DisplayID?
            if let frame, frame.valid {
                let matches = screens.filter { $0.frame.intersects(frame) }
                if matches.count == 1 { display = matches[0].id }
                else { issues.append(matches.isEmpty ? .missingDisplay : .ambiguousDisplay) }
            } else {
                issues.append(.geometry)
            }
            let key = WindowKey(process: process, number: server?.number, token: ax?.token, match: match)
            // An ambiguous, uniquely numbered row may retain presentation
            // identity while ineligible. It can never inherit or supply a
            // trusted identity. Resolving the ambiguity changes the key.
            let unique: Bool
            if let server { unique = server.number != 0 && !duplicates.contains(server.number) }
            else if let ax { unique = ax.token != 0 && !recycled.contains(ax.token) }
            else { unique = false }
            let id: WindowID
            if let known = windows[key], unique {
                id = known
            } else {
                lastWindow += 1
                id = WindowID(session: snapshot.session, epoch: stamp.epoch, generation: lastWindow)
            }
            if unique { current[key] = id }
            result.append(ObservedWindow(
                id: id, number: key.number, app: process, frame: frame?.valid == true ? frame : nil,
                display: display, match: match, role: ax?.role ?? .unknown,
                onScreen: server?.onScreen, minimized: ax?.minimized, hidden: app?.hidden, focused: ax?.focused,
                issues: issues))
        }

        // Never match by proximity. Exact geometry can disambiguate evidence
        // for presentation only when both sources agree on a single candidate.
        for row in input.server.sorted(by: Self.before) {
            let key = row.frame.map { FrameKey(pid: row.pid, frame: $0) }
            let options = key.flatMap { candidates[$0] } ?? []
            let ax = options.first
            let ambiguous = row.number == 0 || duplicates.contains(row.number)
                || (key.flatMap { counts[$0] } ?? 0) > 1 || options.count > 1
                || ax.map { $0.token == 0 || recycled.contains($0.token) } == true
            append(row.pid, row, ambiguous ? nil : ax,
                   ambiguous ? .ambiguous : (ax == nil ? .metadataOnly : .paired))
        }
        for ax in input.access.sorted(by: Self.before) {
            if let frame = ax.frame, counts[FrameKey(pid: ax.pid, frame: frame)] != nil { continue }
            let ambiguous = ax.token == 0 || recycled.contains(ax.token)
            append(ax.pid, nil, ax, ambiguous ? .ambiguous : .accessibilityOnly)
        }
        windows = current
        return result
    }

    // Total ordering also covers corrupt duplicate aliases. Never allow raw
    // source storage order to select a generation or ambiguity explanation.
    private static func frameOrder(_ frame: PointRect?) -> (Int, Int, Int, Int, Int) {
        guard let frame else { return (0, 0, 0, 0, 0) }
        return (1, frame.x, frame.y, frame.width, frame.height)
    }

    private static func flag(_ value: Bool?) -> Int {
        value.map { $0 ? 2 : 1 } ?? 0
    }

    private static func before(_ a: ServerWindow, _ b: ServerWindow) -> Bool {
        if a.number != b.number { return a.number < b.number }
        if a.pid != b.pid { return a.pid < b.pid }
        if a.frame != b.frame { return frameOrder(a.frame) < frameOrder(b.frame) }
        return (flag(a.onScreen), flag(a.transparent)) < (flag(b.onScreen), flag(b.transparent))
    }

    private static func before(_ a: AccessWindow, _ b: AccessWindow) -> Bool {
        if a.token != b.token { return a.token < b.token }
        if a.pid != b.pid { return a.pid < b.pid }
        if a.frame != b.frame { return frameOrder(a.frame) < frameOrder(b.frame) }
        return (a.role.rawValue, flag(a.minimized), flag(a.focused))
            < (b.role.rawValue, flag(b.minimized), flag(b.focused))
    }
}
