import Darwin
import Foundation

package struct MemoryRow: Sendable, Equatable {
    package struct Identity: Sendable, Equatable, Hashable {
        package let pid: pid_t
        package let birth: UInt64
        package let owner: uid_t
        package let name: String

        package init(pid: pid_t, birth: UInt64, owner: uid_t, name: String) {
            self.pid = pid
            self.birth = birth
            self.owner = owner
            self.name = name
        }
    }
    package let id: Identity
    package let footprint: UInt64
    package let controllable: Bool

    package init(id: Identity, footprint: UInt64, controllable: Bool) {
        self.id = id
        self.footprint = footprint
        self.controllable = controllable
    }

    package var size: String {
        let mib = Double(footprint) / 1_048_576
        if mib >= 1024 { return String(format: "%.2f GiB", mib / 1024) }
        if mib < 0.1 { return "<0.1 MiB" }
        return String(format: "%.1f MiB", mib)
    }
}

// Return no command line, executable path, arguments or environment. Rows
// belong to one open panel and never enter the shared observation journal.
package struct Footprints: Sendable {
    package let rows: [MemoryRow]
    package let unavailable: Int
    package let truncated: Bool

    package init(_ samples: [MemoryRow], unavailable: Int = 0, truncated: Bool = false) {
        rows = samples.sorted {
            $0.footprint == $1.footprint ? $0.id.pid < $1.id.pid : $0.footprint > $1.footprint
        }
        self.unavailable = unavailable
        self.truncated = truncated
    }

    package static func sample() -> Footprints? {
        // Include system processes where readable. Never mix resident size,
        // virtual address space or the bar's memory-pressure estimate into this ranking.
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return nil }
        var ids = [pid_t](repeating: 0, count: min(Int(count) + 256, 16_384))
        let capacity = Int32(ids.count * MemoryLayout<pid_t>.stride)
        let n = Int(proc_listallpids(&ids, capacity))
        guard n > 0 else { return nil }
        var items: [MemoryRow] = []
        items.reserveCapacity(min(ids.count, n))
        var missing = 0
        for pid in ids.prefix(n) where pid > 0 {
            if let item = row(pid) { items.append(item) }
            else { missing += 1 }
        }
        return Footprints(items, unavailable: missing, truncated: n >= ids.count)
    }

    private static func name<T>(_ tuple: T) -> String {
        let raw = withUnsafeBytes(of: tuple) { String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self) }
        guard !raw.isEmpty else { return "" }
        return String(raw.unicodeScalars.filter {
            $0.properties.generalCategory != .control && $0.properties.generalCategory != .format &&
                $0.properties.generalCategory != .lineSeparator && $0.properties.generalCategory != .paragraphSeparator
        })
    }

    private static let protected: Set<String> = [
        "halcyon-bar", "AeroSpace", "aerospace", "caffeinate", "launchd", "loginwindow", "WindowServer",
        "WindowManager", "Dock", "ControlCenter", "SystemUIServer", "Finder", "kernel_task"
    ]

    package static func permitted(_ record: MemoryRow.Identity, real: uid_t, saved: uid_t, flags: UInt32) -> Bool {
        let uid = getuid()
        return uid != 0 && record.pid > 1 && record.pid != getpid() && record.pid != getppid() &&
            record.birth != 0 && record.owner == uid && real == uid && saved == uid &&
            flags & UInt32(PROC_FLAG_SYSTEM | PROC_FLAG_INEXIT) == 0 &&
            !record.name.isEmpty && !protected.contains(record.name) && !record.name.hasPrefix("karabiner_")
    }

    // Eligibility is a hint. The ticket repeats this check against an
    // audit token before sending. Never retain a binary's path in the UI.
    static func userPath(_ path: [CChar]) -> Bool {
        path.withUnsafeBytes { raw in
            raw.first == 47 && !raw.starts(with: "/System/Library/".utf8) && !raw.starts(with: "/usr/libexec/".utf8)
        }
    }

    private static func userBinary(_ pid: pid_t) -> Bool {
        var path = [CChar](repeating: 0, count: 4 * Int(PATH_MAX))
        return proc_pidpath(pid, &path, UInt32(path.count)) > 0 && userPath(path)
    }

    static func exited(_ id: MemoryRow.Identity) -> Bool {
        if let sample = row(id.pid) { return sample.id.birth != id.birth }
        var info = proc_bsdinfo()
        let n = Int32(MemoryLayout.size(ofValue: info))
        let result = proc_pidinfo(id.pid, PROC_PIDTBSDINFO, 0, &info, n)
        return result <= 0 && errno == ESRCH
    }

    package static func row(_ pid: pid_t) -> MemoryRow? {
        guard pid > 0 else { return nil }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout.size(ofValue: info))
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_pid == UInt32(pid),
              info.pbi_status != UInt32(SZOMB), info.pbi_flags & UInt32(PROC_FLAG_INEXIT) == 0 else { return nil }
        var usage = rusage_info_v6()
        let result = withUnsafeMutablePointer(to: &usage) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V6, $0)
            }
        }
        guard result == 0, usage.ri_proc_start_abstime != 0, usage.ri_proc_exit_abstime == 0 else { return nil }
        let full = name(info.pbi_name)
        let label = full.isEmpty ? name(info.pbi_comm) : full
        let id = MemoryRow.Identity(pid: pid, birth: usage.ri_proc_start_abstime, owner: info.pbi_uid,
                                    name: label.isEmpty ? "Unavailable" : label)
        return MemoryRow(id: id, footprint: usage.ri_phys_footprint,
                         controllable: !label.isEmpty && permitted(id, real: info.pbi_ruid,
                                                                  saved: info.pbi_svuid, flags: info.pbi_flags) && userBinary(pid))
    }
}
