import CoreGraphics
import CryptoKit
import Darwin
import DesktopCore
import Foundation
import LocalSystem

private struct Monitor: Decodable {
    let index: Int
    let display: UInt32
    let main: Bool
    enum CodingKeys: String, CodingKey {
        case index = "monitor-id"
        case display = "monitor-appkit-nsscreen-screens-id"
        case main = "monitor-is-main"
    }
}
private struct Alias: Decodable {
    let name: String
    let index: Int
    let display: UInt32
    let visible: Bool
    let focused: Bool
    enum CodingKeys: String, CodingKey {
        case name = "workspace"
        case index = "monitor-id"
        case display = "monitor-appkit-nsscreen-screens-id"
        case visible = "workspace-is-visible"
        case focused = "workspace-is-focused"
    }
}
private struct Leaf: Decodable {
    let id: UInt64
    let native: UInt32
    let pid: Int32
    let name: String
    let index: Int
    enum CodingKeys: String, CodingKey {
        case id = "window-id"
        case native = "window-id-native"
        case pid = "app-pid"
        case name = "workspace"
        case index = "monitor-id"
    }
}

package protocol PlatformEvidence {
    func panels() throws -> [PanelSample]
    func windows() throws -> [UInt32: Int32]
    func incarnation(_ pid: Int32) throws -> UInt64
}

struct Host: PlatformEvidence {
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
    private var screens: [Int: UInt32] = [:]
    private var spaces: [String: (Space, Int)] = [:]

    package init(policy: DesktopPolicy, salt: String) {
        var table: [String: Space] = ["0": Space(SpaceID("internal.park"), .internalCandidate)]
        for (idx, id) in policy.slots.enumerated() {
            table[String(idx + 1)] = Space(id, .owner)
            table["solo\(idx+1)"] = Space(SpaceID("internal.solo.\(idx+1)"), .internalCandidate)
        }
        self.labels = table
        self.salt = salt
    }
    private func name(_ value: String) throws -> Space {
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
        guard lines == ["aerospace CLI client version: \(pin)", "AeroSpace.app server version: \(pin)"]
        else { throw Reason.incompatible }
        return version
    }

    package mutating func monitors(_ data: Data, platform: any PlatformEvidence) throws -> [PanelSample] {
        screens.removeAll()
        let rows = try JSONDecoder().decode([Monitor].self, from: data)
        let ds = try platform.panels()
        guard rows.count == ds.count, !rows.isEmpty, rows.count <= 64 else { throw Reason.missingDisplay }
        var seen = Set<UInt32>()
        for row in rows {
            guard row.index > 0, screens[row.index] == nil, seen.insert(row.display).inserted else {
                throw Reason.duplicateIdentity
            }
            guard ds.contains(where: { $0.token == row.display && $0.main == row.main }) else {
                throw Reason.inconsistentAssignment
            }
            screens[row.index] = row.display
        }
        return ds
    }

    package mutating func workspaces(_ data: Data) throws -> ([PlacementSample], Reading<SpaceID>) {
        spaces.removeAll()
        let rows = try JSONDecoder().decode([Alias].self, from: data)
        guard rows.count <= 4096 else { throw Reason.resourceLimit }
        var placements: [PlacementSample] = []
        var focus: [SpaceID] = []
        for row in rows {
            let space = try name(row.name)
            guard spaces[row.name] == nil else { throw Reason.duplicateIdentity }
            guard screens[row.index] == row.display else { throw Reason.inconsistentAssignment }
            spaces[row.name] = (space, row.index)
            placements.append(PlacementSample(space, display: row.display, visible: row.visible))
            if row.focused { focus.append(space.id) }
        }
        return (placements, focus.count == 1 ? .value(focus[0], at: 0) : .conflict(.ambiguousFocus))
    }

    package func membership(_ data: Data, platform: any PlatformEvidence) throws -> [WindowSample] {
        let rows = try JSONDecoder().decode([Leaf].self, from: data)
        guard rows.count <= 16_384 else { throw Reason.resourceLimit }
        let owners = try platform.windows()
        var births: [Int32: UInt64] = [:]
        var result: [WindowSample] = []
        var found = Set<UInt32>()
        for row in rows {
            guard let (space, monitor) = spaces[row.name], monitor == row.index else {
                throw Reason.inconsistentAssignment
            }
            guard row.id == row.native, owners[row.native] == row.pid else { throw Reason.unconfirmedWindow }
            guard found.insert(row.native).inserted else { throw Reason.duplicateIdentity }
            if births[row.pid] == nil { births[row.pid] = try platform.incarnation(row.pid) }
            result.append(
                WindowSample(row.id, process: row.pid, incarnation: births[row.pid]!, space: space.id))
        }
        return result
    }
}

func unavailable<T>(_ error: any Error) -> Reading<T> {
    let reason = (error as? Reason) ?? .malformed
    switch reason {
    case .missingDisplay, .missingSlot, .unconfirmedWindow: return .incomplete(reason)
    case .inconsistentAssignment, .duplicateIdentity, .ambiguousFocus, .identityChanged:
        return .conflict(reason)
    default: return .failed(reason)
    }
}
