import CoreGraphics
import DesktopCore
import Foundation
import NativeObservation
import WindowInventory

func inventoryChecks() throws {
    let baseline = InventoryFixture.evidence()
    var partial = baseline
    partial.issues = [.limitedNotifications]
    var limited = InventoryReducer(session: SessionID("incomplete-notifications"))
    try check(limited.commit(partial, stamp: limited.next!, at: partial.sampledAt)
              && limited.snapshot.issues.contains(.limitedNotifications)
              && limited.snapshot.quality == .partial && !limited.snapshot.completeMembership
              && limited.snapshot.windows.contains(where: \.eligible), "unsupported notifications hidden")
    var reducer = InventoryReducer(session: SessionID("oracle"), epoch: 7)
    func commit(_ input: InventoryEvidence) throws -> InventorySnapshot {
        guard let stamp = reducer.next, reducer.commit(input, stamp: stamp, at: input.sampledAt) else {
            throw CheckError("rejected complete seed")
        }
        return reducer.snapshot
    }

    let original = try commit(baseline)
    try check(original.revision == 1 && original.topology == 1, "unexpected revision")
    try check(original.coherent && !original.completeMembership && original.quality == .partial, "membership authority")
    try check(original.windows.map(\.match) == [.paired, .paired, .paired, .ambiguous, .metadataOnly],
              "joined the wrong instance")
    try check(original.windows.map(\.eligible) == [true, true, true, false, true], "eligibility")
    try check(original.displays.map(\.scale) == [2, 1] && original.displays[1].frame.x < 0, "mixed displays")
    let first = original.windows[0]
    let external = original.displays[1]
    try check(original.windows[4].display == external.id && original.applications[4].accessibility == .denied,
              "denied AX app lost its independent CG evidence")
    var input = baseline
    input.applications.reverse()
    input.access.reverse()
    input.server.reverse()
    input.displays.reverse()
    input.sampledAt += 1
    let ordered = try commit(input)
    try check(ordered.windows == original.windows && ordered.revision == original.revision,
              "unchanged evidence churned identity or revisions")
    try check(!reducer.commit(input, stamp: original.stamp, at: input.sampledAt), "accepted stale stamp")
    try check(!reducer.commit(input, stamp: .init(epoch: 8, sequence: 3), at: input.sampledAt), "changed epoch")
    try check(ordered == reducer.snapshot, "late result modified owner")
    let expires = ordered.sampledAt + ordered.ttl
    try check(ordered.isCurrent(at: expires - 1) && !ordered.isCurrent(at: expires), "inclusive TTL")
    let stale = ordered.aged(at: expires)
    try check(stale.quality == .stale && !stale.windows.contains(where: \.eligible), "expired windows actionable")

    input = baseline
    input.sampledAt += 2
    let shifted = PointRect(-1450, 50, 780, 700)
    input.server[0] = ServerWindow(number: 21, pid: 100, frame: shifted, onScreen: true)
    input.access[0] = AccessWindow(token: 1, pid: 100, frame: shifted, minimized: false, focused: true)
    let moved = try commit(input)
    try check(moved.windows[0].id == first.id && moved.windows[0].display == external.id,
              "geometry was used as identity")
    try check(moved.revision > original.revision && moved.topology == original.topology, "missed geometry change")
    input.access[0] = AccessWindow(token: 1, pid: 100, frame: shifted, minimized: true, focused: false)
    let hidden = try commit(input)
    let flagged = hidden.windows[0]
    try check(flagged.id == first.id && flagged.onScreen == true && flagged.minimized == true
              && !flagged.eligible && hidden.revision > moved.revision, "collapsed visibility evidence")

    input.access[0] = AccessWindow(token: 77, pid: 100, frame: shifted)
    let recreated = try commit(input)
    try check(recreated.windows[0].id != first.id && recreated.windows[0].eligible, "recycled AX element")
    input.applications[0] = ObservedApplication(
        process: ProcessIdentity(pid: 100, birth: 999), name: "Editor", access: .observed)
    let restarted = try commit(input)
    try check(restarted.windows[0].id != recreated.windows[0].id, "PID reuse")
    var absent = input
    absent.server.removeFirst()
    absent.access.removeFirst()
    _ = try commit(absent)
    let returned = try commit(input)
    try check(returned.windows[0].id != restarted.windows[0].id, "alias reappearance after absence")

    let screen = input.displays[1]
    input.displays[1] = DisplayEvidence(
        attachment: screen.attachment, number: 9, frame: screen.frame, usable: screen.usable,
        builtIn: false, main: false, scale: 1, notch: 0)
    let renumbered = try commit(input)
    try check(renumbered.displays[1].id == external.id && renumbered.topology > returned.topology,
              "display number was treated as attachment")
    input.displays.removeLast()
    let lost = try commit(input)
    try check(lost.windows[0].display == nil && !lost.windows[0].eligible, "fallback after display loss")
    input.displays.append(screen)
    let reconnected = try commit(input)
    try check(reconnected.displays[1].id != external.id && reconnected.windows[0].id == returned.windows[0].id,
              "display attachment reused or window changed")

    input.sampledAt += reconnected.ttl
    let renewed = try commit(input)
    try check(renewed.windows[0].id != reconnected.windows[0].id && renewed.displays[0].id != original.displays[0].id,
              "expiry retained authority")
    let outdated = reducer.next!
    let skipped = Stamp(epoch: outdated.epoch, sequence: outdated.sequence + 1)
    try check(!reducer.commit(input, stamp: skipped, at: input.sampledAt), "missed gap")
    try check(!reducer.snapshot.coherent && reducer.snapshot.issues == [.sourceGap], "gap not sticky")
    try check(!reducer.commit(input, stamp: outdated, at: input.sampledAt), "accepted pre-gap callback")
    let seeded = try commit(input)
    try check(seeded.stamp.epoch == outdated.epoch + 1 && seeded.windows[0].id != renewed.windows[0].id,
              "reseeding did not fence old epoch")

    try conflictCases()
}

private func conflictCases() throws {
    let base = InventoryFixture.evidence()
    func sample(_ edit: (inout InventoryEvidence) -> Void) -> InventorySnapshot {
        var value = base
        edit(&value)
        var reducer = InventoryReducer(session: SessionID("conflict"))
        reducer.commit(value, stamp: reducer.next!, at: value.sampledAt)
        return reducer.snapshot
    }

    let uncertain = sample {
        $0.server[0] = ServerWindow(number: 21, pid: 100, frame: base.server[0].frame, onScreen: true, transparent: nil)
    }.windows[0]
    try check(uncertain.onScreen == true && uncertain.issues == [.opacityUnknown] && !uncertain.eligible,
              "opacity was used to infer ordering or admit a window")

    for state in [AccessibilityState.denied, .timedOut, .unresponsive, .unsupported] {
        let view = sample {
            $0.applications[0] = ObservedApplication(process: base.applications[0].id, name: "App", access: state)
            $0.access.removeFirst()
        }
        try check(view.applications[0].accessibility == state && view.windows[0].match == .metadataOnly
                  && view.windows[0].eligible, "metadata-only coverage")
    }
    let contrary = sample {
        $0.applications[0] = ObservedApplication(process: base.applications[0].id, name: "App", access: .denied)
    }
    try check(!contrary.windows[0].eligible && contrary.windows[0].issues.contains(.ambiguousMatch),
              "matched stale AX row despite denied state")
    let waiting = sample { $0.access.removeFirst() }
    try check(!waiting.windows[0].eligible && waiting.windows[0].issues.contains(.ambiguousMatch),
              "AX disagreed but match was treated as known")
    let denied = sample {
        $0.applications[0] = ObservedApplication(
            process: ProcessIdentity(pid: 100, birth: 0), name: "Unidentified", access: .unavailable)
    }
    try check(!denied.windows[0].eligible && denied.windows[0].issues.contains(.missingBirth), "missing birth")
    let unclear = sample { $0.server.append(ServerWindow(number: 21, pid: 999, frame: nil, onScreen: false)) }
    try check(unclear.windows.prefix(2).allSatisfy { !$0.eligible && $0.match == .ambiguous }, "duplicated alias")
    func conflictingAliases(reverse: Bool) -> InventorySnapshot {
        sample {
            $0.server.append(ServerWindow(number: 21, pid: 100, frame: base.server[0].frame, onScreen: nil))
            $0.server.append(ServerWindow(number: 21, pid: 100, frame: base.server[0].frame, onScreen: false))
            $0.access.append(AccessWindow(token: 55, pid: 101, frame: nil, role: .unknown, minimized: true))
            $0.access.append(AccessWindow(token: 55, pid: 101, frame: nil, role: .unknown, minimized: false))
            if reverse {
                $0.server.reverse()
                $0.access.reverse()
            }
        }
    }
    try check(conflictingAliases(reverse: false) == conflictingAliases(reverse: true),
              "ambiguous evidence depended on storage order")
    let orphan = sample { $0.server.removeFirst() }
    try check(orphan.windows.last?.match == .accessibilityOnly && orphan.windows.last?.eligible == false,
              "AX-only creation treated as verified")
    let spanning = sample {
        let frame = PointRect(-40, 30, 300, 60)
        $0.access[0] = AccessWindow(token: 1, pid: 100, frame: frame)
        $0.server[0] = ServerWindow(number: 21, pid: 100, frame: frame, onScreen: true)
    }
    try check(!spanning.windows[0].eligible && spanning.windows[0].issues.contains(.ambiguousDisplay),
              "spanning window automatically assigned")
    let sheet = sample { $0.access[0] = AccessWindow(token: 1, pid: 100, frame: base.access[0].frame, role: .sheet) }
    try check(!sheet.windows[0].eligible && sheet.windows[0].issues.contains(.unsupportedRole), "managed sheet")
    let oversize = sample { $0.server = Array(repeating: base.server[0], count: 2049) }
    try check(!oversize.coherent && oversize.issues == [.truncated], "oversized seed")
    let overApp = sample { $0.access = Array(repeating: base.access[0], count: 129) }
    try check(!overApp.coherent && overApp.issues == [.truncated], "oversized app")
    let conflicting = sample { $0.applications.append(base.applications[0]) }
    try check(!conflicting.coherent && conflicting.issues == [.processChanged], "competing process IDs")
    let duplicate = sample { $0.displays.append(base.displays[1]) }
    try check(!duplicate.coherent && duplicate.issues == [.ambiguousDisplay], "competing attachment")
    let negativeGeometry = sample {
        $0.displays[0] = DisplayEvidence(attachment: 1, number: 1, frame: PointRect(Int.max, 0, Int.max, 100),
                                         usable: PointRect(0, 0, 30, 20), builtIn: true, main: true, scale: 2, notch: 0)
    }
    try check(!negativeGeometry.coherent, "unchecked coordinate arithmetic")
}

// Only synthetic dictionaries reach the real metadata parser. No call to the
// system's enumeration API, permission service or AX objects is made.
func metadataChecks() throws {
    let bounds = CGRect(x: -100.6, y: 8.2, width: 80.3, height: 51.5).dictionaryRepresentation
    let row: [String: Any] = [
        kCGWindowLayer as String: 0, kCGWindowOwnerPID as String: 101, kCGWindowNumber as String: 14,
        kCGWindowBounds as String: bounds, kCGWindowIsOnscreen as String: true,
        kCGWindowAlpha as String: 0, kCGWindowName as String: "Synthetic and intentionally ignored",
    ]
    var selfRow = row
    selfRow[kCGWindowOwnerPID as String] = 3
    let ignored = [kCGWindowLayer as String: 8]
    let parsed = try WindowMetadata.decode([selfRow, ignored, row], excluding: 3)
    try check(parsed.count == 1 && parsed[0].pid == 101 && parsed[0].number == 14 && parsed[0].transparent == true
              && parsed[0].onScreen == true && parsed[0].frame == PointRect(-101, 8, 81, 52), "parser or rounding")
    for (field, value) in [
        (kCGWindowIsOnscreen, 2 as Any?), (kCGWindowIsOnscreen, -1), (kCGWindowIsOnscreen, nil),
        (kCGWindowAlpha, Double.nan), (kCGWindowAlpha, Double.infinity), (kCGWindowAlpha, -1),
        (kCGWindowAlpha, true), (kCGWindowAlpha, 1.1), (kCGWindowAlpha, nil),
    ] {
        var malformed = row
        malformed[kCGWindowAlpha as String] = 1
        malformed[field as String] = value
        let candidate = try WindowMetadata.decode([malformed], excluding: 3)
        if field == kCGWindowIsOnscreen {
            let ordering: Bool? = value == nil ? false : nil
            try check(candidate.first?.onScreen == ordering && candidate.first?.transparent == false,
                      "absent or malformed ordering changed opacity")
        } else {
            try check(candidate.first?.onScreen == true && candidate.first?.transparent == nil,
                      "bad opacity changed reported ordering")
        }
    }
    let sameFrame = PointRect(0, 0, 510, 730)
    let peer = AccessWindow(token: 9, pid: 33, frame: sameFrame, focused: true)
    let left = AccessWindow(token: 8, pid: 2, frame: sameFrame)
    let right = AccessWindow(token: 9, pid: 2, frame: sameFrame)
    var rows = [left, right, peer]
    WindowFocus.annotate(pid: 2, before: 9, after: 9, windows: &rows)
    try check(rows.map(\.focused) == [false, true, true], "app focus leaked or depended on geometry")
    for (before, after): (UInt64?, UInt64?) in [(9, 8), (7, 7), (nil, nil), (9, nil), (nil, 9)] {
        WindowFocus.annotate(pid: 2, before: before, after: after, windows: &rows)
        try check(rows.map(\.focused) == [nil, nil, true], "inferred focused window from missing or changing focus")
    }
    rows.append(right)
    WindowFocus.annotate(pid: 2, before: 9, after: 9, windows: &rows)
    try check(rows.map(\.focused) == [nil, nil, true, nil], "focused an ambiguous window")
    let badIDs: [Any] = [false, true, 1.25, Double.nan, Double.infinity, UInt64.max, -1, 0]
    for number in badIDs {
        var malformed = row
        malformed[kCGWindowNumber as String] = number
        do {
            _ = try WindowMetadata.decode([malformed], excluding: 3)
            throw CheckError("aliased invalid number")
        } catch InventoryIssue.malformed {}
    }
    for field in [kCGWindowNumber, kCGWindowOwnerPID, kCGWindowLayer] {
        var malformed = row
        malformed[field as String] = nil
        do {
            _ = try WindowMetadata.decode([malformed], excluding: 3)
            throw CheckError("malformed input admitted")
        } catch InventoryIssue.malformed {}
    }
}
