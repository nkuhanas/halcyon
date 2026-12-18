import AppKit
import HalcyonUI
import CoreGraphics
import Foundation
import OwnerDesktop

// Metadata only. No names, titles, screenshots or foreground requests.
struct ServerCut {
    struct Row: Equatable {
        let alias: UInt32
        let pid: pid_t
        let frame: Rect
        let layer: Int
        let onScreen: Bool
        // Preserve the physical level for outline and compositor readback.
        // In particular never admit unrelated apps' panels at this level.
        let workspaceFloat: Bool
        var manageable: Bool { layer == 0 || workspaceFloat }
    }
    let rows: [UInt32: Row]
    // The complete inventory has no z-order guarantee. Only visible-only
    // and at-or-above queries may use these rows as a front-to-back stack.
    let order: [Row]
    let byPID: [pid_t: [Row]]

    init(single: UInt32? = nil, visibleOnly: Bool = false) throws {
        let scope: CGWindowListOption = visibleOnly ? .optionOnScreenOnly : .optionAll
        let options: CGWindowListOption = single == nil ? [scope, .excludeDesktopElements] : .optionIncludingWindow
        try self.init(options: options, relativeTo: single ?? kCGNullWindowID)
    }

    init(atOrAbove number: UInt32) throws {
        guard number != 0 else { throw WMFailure.missingWindow }
        try self.init(options: [.optionOnScreenAboveWindow, .optionIncludingWindow, .excludeDesktopElements],
                      relativeTo: number)
    }

    private init(options: CGWindowListOption, relativeTo number: CGWindowID) throws {
        guard let raw = CGWindowListCopyWindowInfo(options, number) as? [[String: Any]],
              raw.count <= 32_768 else { throw TrialError.inventory }
        if raw.isEmpty {
            if number != kCGNullWindowID { throw WMFailure.missingWindow }
            throw TrialError.inventory
        }
        var result: [UInt32: Row] = [:]
        var z: [Row] = []
        var byPID: [pid_t: [Row]] = [:]
        var hosts: [pid_t: Bool] = [:]
        for entry in raw {
            guard let pid = entry[kCGWindowOwnerPID as String] as? pid_t, pid > 1,
                  let number = entry[kCGWindowNumber as String] as? UInt32, number != 0,
                  let layer = entry[kCGWindowLayer as String] as? Int,
                  let dictionary = entry[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dictionary),
                  let frame = Rect(bounds) else { continue }
            let elevated = layer == WorkspaceLayer.floating.rawValue && pid != getpid()
            if elevated, hosts[pid] == nil {
                hosts[pid] = WorkspaceClient.accepts(NSRunningApplication(processIdentifier: pid))
            }
            let row = Row(alias: number, pid: pid, frame: frame, layer: layer,
                          onScreen: entry[kCGWindowIsOnscreen as String] as? Bool == true,
                          workspaceFloat: elevated && hosts[pid] == true)
            guard result.updateValue(row, forKey: number) == nil else { throw TrialError.inventory }
            byPID[pid, default: []].append(row)
            if row.onScreen { z.append(row) }
        }
        rows = result
        order = z
        self.byPID = byPID
    }
}
