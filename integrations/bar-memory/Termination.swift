import AppKit
import Darwin
import Foundation

// Local RAM panel only. Resolve a name right for the selected row, never a
// task control port. A Darwin audit token binds signals to one PID generation.
// There is deliberately no numeric-PID signal fallback or privilege escalation.
@MainActor
package final class EndRequest {
    package enum Choice { case quit, force }
    package enum Result: Equatable { case submitted, changed, denied, expired, alreadySent }
    package let row: MemoryRow
    package let isApplication: Bool
    private let issued: UInt64
    private var token: audit_token_t
    private var sent = false
    private let application: NSRunningApplication?

    private static func identityToken(_ pid: pid_t) -> audit_token_t? {
        var name = mach_port_t()
        guard task_name_for_pid(mach_task_self_, pid, &name) == KERN_SUCCESS else { return nil }
        defer { mach_port_deallocate(mach_task_self_, name) }
        var result = audit_token_t()
        let words = MemoryLayout<audit_token_t>.size / MemoryLayout<integer_t>.size
        var count = mach_msg_type_number_t(words)
        let resultCode = withUnsafeMutablePointer(to: &result) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: words) { bytes in
                task_info(name, task_flavor_t(TASK_AUDIT_TOKEN), bytes, &count)
            }
        }
        guard resultCode == KERN_SUCCESS, count == words else { return nil }
        return result
    }

    private static func permittedPath(_ token: inout audit_token_t) -> Bool {
        var path = [CChar](repeating: 0, count: 4 * Int(PATH_MAX))
        guard proc_pidpath_audittoken(&token, &path, UInt32(path.count)) > 0 else { return false }
        return Footprints.userPath(path)
    }

    private static func matches(_ id: MemoryRow.Identity) -> Bool {
        guard let current = Footprints.row(id.pid) else { return false }
        return current.id == id && current.controllable
    }

    package init?(_ target: MemoryRow, now: UInt64 = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) {
        guard target.controllable, Self.matches(target.id),
              var proof = Self.identityToken(target.id.pid), Self.permittedPath(&proof) else { return nil }
        let app = NSRunningApplication(processIdentifier: target.id.pid)
        guard Self.matches(target.id) else { return nil }
        row = target
        issued = now
        token = proof
        application = app?.activationPolicy == .regular ? app : nil
        isApplication = application != nil
    }

    package func submit(_ choice: Choice,
                        now: UInt64 = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) -> Result {
        guard !sent else { return .alreadySent }
        sent = true
        guard now >= issued, now - issued < 30_000_000_000 else { return .expired }
        guard Self.matches(row.id), Self.permittedPath(&token) else { return .changed }
        if choice == .quit, let application {
            // Let an application offer to save changes. Never auto-escalate.
            guard !application.isTerminated, application.processIdentifier == row.id.pid else { return .changed }
            return application.terminate() ? .submitted : .denied
        }
        let result = proc_signal_with_audittoken(&token, choice == .force ? SIGKILL : SIGTERM)
        if result == 0 { return .submitted }
        return result == ESRCH ? .changed : .denied
    }
}
