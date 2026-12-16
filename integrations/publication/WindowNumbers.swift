import CoreGraphics
import DesktopCore

// Passive metadata only, shared with R1. Discard the source dictionaries
// immediately. No geometry, application names, titles or pixels are retained.
extension Watcher {
    package static func windowOwners() throws -> [UInt32: Int32] {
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
}
