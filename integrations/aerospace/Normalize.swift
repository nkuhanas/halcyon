import AppKit
import CoreGraphics
import CryptoKit
import Darwin
import DesktopCore
import Foundation
import LocalSystem

package protocol PlatformEvidence {
    func panels() throws -> [PanelSample]
    func screenOrder() throws -> [UInt32]
    func windows() throws -> [UInt32: Int32]
    func incarnation(_ pid: Int32) throws -> UInt64
}

struct Host: PlatformEvidence {
    // The rail uses a one-based position in NSScreen.screens. Re-read the array
    // in the supervised worker and keep all AppKit objects inside this call.
    func screenOrder() throws -> [UInt32] {
        try NSScreen.screens.map { screen in
            guard let token = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32,
                token != 0, CGDisplayIsInMirrorSet(token) == 0
            else { throw Reason.inconsistentAssignment }
            return token
        }
    }

    func panels() throws -> [PanelSample] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 64)
        var n: UInt32 = 0
        guard CGGetActiveDisplayList(64, &ids, &n) == .success, n > 0, n < 64 else {
            throw Reason.missingDisplay
        }
        return ids.prefix(Int(n)).map { id in
            let f = CGDisplayBounds(id)
            return PanelSample(
                id, builtIn: CGDisplayIsBuiltin(id) != 0, main: CGDisplayIsMain(id) != 0,
                x: Int(f.minX), y: Int(f.minY), width: Int(f.width), height: Int(f.height))
        }
    }

    func windows() throws -> [UInt32: Int32] {
        // WindowServer can list parked windows. Onscreen-only filtering would erase valid membership.
        guard let rows = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]],
            !rows.isEmpty, rows.count <= 65_536
        else { throw Reason.unconfirmedWindow }
        var ids: [UInt32: Int32] = [:]
        for row in rows {
            if let id = row[kCGWindowNumber as String] as? UInt32,
                let owner = row[kCGWindowOwnerPID as String] as? Int32
            {
                guard ids.updateValue(owner, forKey: id) == nil else { throw Reason.duplicateIdentity }
            }
        }
        guard !ids.isEmpty else { throw Reason.unconfirmedWindow }
        return ids
    }

    func incarnation(_ pid: Int32) throws -> UInt64 {
        var details = proc_bsdinfo()
        let size = Int32(MemoryLayout.size(ofValue: details))
        guard pid > 0, proc_pidinfo(pid, Int32(PROC_PIDTBSDINFO), 0, &details, size) == size,
            details.pbi_pid == UInt32(pid), details.pbi_start_tvsec > 0
        else { throw Reason.unconfirmedWindow }
        return details.pbi_start_tvsec * 1_000_000 + details.pbi_start_tvusec
    }
}

package struct Normalizer {
    package static let version = "0.22.1-Beta"
    private static let revision = "381b3e2b6436024636138a3df11d2922860b1830"
    private let labels: [String: Space]
    private let salt: String
    private let aliasLifetime: Tick
    package init(policy: DesktopPolicy, salt: String) {
        var table: [String: Space] = ["0": Space(SpaceID("internal.park"), .internalCandidate)]
        for (idx, id) in policy.slots.enumerated() {
            table[String(idx + 1)] = Space(id, .owner)
            table["solo\(idx+1)"] = Space(SpaceID("internal.solo.\(idx+1)"), .internalCandidate)
        }
        aliasLifetime = policy.limits[.membership]!
        self.labels = table
        self.salt = salt
    }
    func name(_ value: String) throws -> Space {
        guard !value.isEmpty, value.utf8.count <= 512 else { throw Reason.malformed }
        if let slot = labels[value] { return slot }
        // An unknown name might itself contain document data. Never use it as an agent grant.
        let digest = SHA256.hash(data: Data((salt + value).utf8)).prefix(16).map {
            String(format: "%02x", $0)
        }.joined()
        return Space(SpaceID("other." + digest), .additional)
    }

    package static func verifyVersion(_ data: Data) throws -> String {
        let lines = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline)
        let pin = "\(version) \(revision)"
        guard !lines.contains(where: { $0.contains("Unknown. The server is not responding") }) else {
            throw Reason.unreachable
        }
        guard lines == ["aerospace CLI client version: \(pin)", "AeroSpace.app server version: \(pin)"]
        else { throw Reason.incompatible }
        return version
    }

}

func unavailable<T>(_ error: any Error) -> Reading<T> {
    let reason = (error as? Reason) ?? .malformed
    switch reason {
    case .missingDisplay, .missingSlot, .unconfirmedWindow, .incompleteInventory: return .incomplete(reason)
    case .inconsistentAssignment, .duplicateIdentity, .ambiguousFocus, .identityChanged:
        return .conflict(reason)
    default: return .failed(reason)
    }
}
package struct FocusHint: Sendable {
    package let workspace: String
    package let alias: UInt64?
    package let received: Tick
    package init(_ name: String, alias: UInt64?, received: Tick) {
        workspace = name
        self.alias = alias
        self.received = received
    }
}

extension Normalizer {
    private func reportedCounts(_ value: Data, rows: [PlacementSample]) throws -> [SpaceID: Int] {
        guard let text = String(data: value, encoding: .utf8), text.hasPrefix(" "), text.hasSuffix(" \n"),
            text.dropLast().allSatisfy({ $0 == " " || ($0.isASCII && $0.isNumber) })
        else { throw Reason.malformed }
        var counts: [SpaceID: Int] = [:]
        for row in rows where row.space.kind == .owner { counts[row.space.id] = 0 }
        let tokens = text.dropLast().split(separator: " ")
        guard tokens.count <= 16_384 else { throw Reason.outputLimit }
        for item in tokens {
            guard let space = labels[String(item)], counts[space.id] != nil else {
                throw Reason.inconsistentAssignment
            }
            counts[space.id, default: 0] += 1
        }
        return counts
    }

    // Projections must remain usable when this independently published cache is absent.
    // The rail may rewrite placement on a focus change without resampling assignment.
    package func reconcile(
        _ note: Publication, focus: FocusHint?, at now: Tick,
        platform: any PlatformEvidence, into r: inout Observation
    ) throws {
        guard let text = String(data: note.placements.data, encoding: .utf8), text.hasSuffix("\n")
        else { throw Reason.malformed }
        let lines = text.dropLast().split(separator: "\n", omittingEmptySubsequences: false)
        guard (1...4096).contains(lines.count) else { throw Reason.outputLimit }
        let order = try platform.screenOrder()
        let ids = Set(order)
        guard let panels = r.displays.value, !panels.isEmpty, panels.count == order.count,
            order.count <= 64, !ids.contains(0), ids.count == panels.count,
            panels.filter(\.main).map(\.token) == [order[0]], ids == Set(panels.map(\.token))
        else { throw Reason.inconsistentAssignment }
        var rows: [PlacementSample] = []
        var seen = Set<SpaceID>()
        var current: [SpaceID] = []
        for line in lines {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard fields.count == 4, let ordinal = UInt32(fields[1]), ordinal != 0,
                let visible = Bool(String(fields[2])), let selected = Bool(String(fields[3]))
            else { throw Reason.malformed }
            guard ordinal <= order.count else { throw Reason.inconsistentAssignment }
            let display = order[Int(ordinal) - 1]
            let key = try name(String(fields[0]))
            guard seen.insert(key.id).inserted else { throw Reason.duplicateIdentity }
            rows.append(PlacementSample(key, display: display, visible: visible))
            if selected { current.append(key.id) }
        }
        r.placement = .reported(rows, at: now, priorAge: note.placements.age, reason: .indirectPublication)
        var leaves: [WindowSample] = []
        var age: Tick = 0
        if let focus, focus.received <= now, let hint = try? name(focus.workspace) {
            if current.count != 1 || current.first != hint.id {
                r.focus = .conflict(.ambiguousFocus)
            } else {
                let hintAge = now - focus.received
                if hintAge <= note.placements.age {
                    r.focus = .reported(hint.id, at: now, priorAge: hintAge, reason: .focusHint)
                } else {
                    r.focus = .reported(
                        hint.id, at: now, priorAge: note.placements.age, reason: .indirectPublication)
                }
                // The subscription ID can be opaque. A CG match is a candidate only.
                // Never use it for authority or claim list completeness.
                if hintAge < aliasLifetime, let value = focus.alias, let alias = UInt32(exactly: value),
                    alias != 0,
                    let pid = try? platform.windows()[alias], let birth = try? platform.incarnation(pid)
                {
                    leaves.append(WindowSample(value, process: pid, incarnation: birth, space: hint.id))
                    age = hintAge
                }
            }
        } else if current.count == 1 {
            r.focus = .reported(
                current[0], at: now, priorAge: note.placements.age, reason: .indirectPublication)
        } else {
            r.focus = .conflict(.ambiguousFocus)
        }
        if let file = note.occupancy {
            do {
                let counts = try reportedCounts(file.data, rows: rows)
                if leaves.contains(where: { counts[$0.space] == 0 }) {
                    r.windows = .conflict(.inconsistentAssignment)
                    return
                }
                age = max(file.age, age)
                r.publishedCounts = counts
            } catch {
                r.windows = unavailable(error)
                return
            }
        }
        if leaves.isEmpty && r.publishedCounts == nil {
            r.windows = .incomplete(.incompleteInventory)
        } else {
            r.windows = .reported(leaves, at: now, priorAge: age, reason: .incompleteInventory)
        }
    }
}
