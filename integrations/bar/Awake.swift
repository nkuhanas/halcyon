import BarChild
import Darwin
import Foundation
import IOKit.pwr_mgt

// The setting and the display assertion are different facts. Only the
// explicitly installed login bar is allowed to reconcile the existing job.
package struct Awake: Sendable {
    package struct Birth: Sendable, Equatable {
        package let pid: pid_t
        package let start: UInt64
        package init(_ pid: pid_t, _ start: UInt64) { self.pid = pid; self.start = start }
    }
    package enum Job: Sendable, Equatable { case absent, exited, running(Birth), unknown }
    package enum State: String, Sendable { case checking, normal, held, unconfirmed }
    package private(set) var state: State = .checking
    package private(set) var checks: UInt64 = 0
    package private(set) var attempts: UInt64 = 0
    private var cached: Job = .unknown
    private var nextLookup: UInt64 = 0
    private var nextRepair: UInt64 = 0

    package init() {}

    package mutating func maintain(disabled: Bool?, at now: UInt64) {
        check(disabled: disabled, at: now, lookup: Self.job, holding: Self.holding,
              repair: Clients.reconcileDisplay)
    }

    package mutating func check(disabled: Bool?, at now: UInt64, lookup: () -> Job,
                                holding: (Birth) -> Bool?, repair: (Bool) -> Bool) {
        checks &+= 1
        state = .unconfirmed
        guard let disabled else { cached = .unknown; return }
        if now < nextLookup {
            switch cached {
            case .running(let birth) where disabled && holding(birth) == true:
                state = .held
                return
            case .absent where !disabled:
                state = .normal
                return
            default: break
            }
        }
        // Re-resolve the label on changes, on lost process identity and once
        // a minute. Never remove a similarly named or unrecognized job.
        cached = lookup()
        nextLookup = now &+ 60_000_000_000
        switch (disabled, cached) {
        case (_, .unknown): return
        case (false, .absent): state = .normal; return
        case (true, .running(let birth)):
            state = holding(birth) == true ? .held : .unconfirmed
            return
        case (_, .exited), (true, .absent), (false, .running): break
        }
        guard now >= nextRepair else { return }
        attempts &+= 1
        nextRepair = now &+ 15_000_000_000
        cached = .unknown
        guard repair(disabled) else { return }
        cached = lookup()
        switch (disabled, cached) {
        case (true, .running(let birth)) where holding(birth) == true: state = .held
        case (false, .absent): state = .normal
        default: break
        }
    }

    private static let name = "io.nightstand.sleep-display"

    private static func job() -> Job {
        // launchctl list returns 113 only for an absent service on this host.
        guard let reply = try? BarChild.capture("/bin/launchctl", ["list", name], timeout: 700_000_000,
                                                limit: 4096, emptyOnExit: 113) else { return .unknown }
        return parse(reply, birth: Self.birth)
    }

    package static func parse(_ reply: Data, birth: (pid_t) -> Birth?) -> Job {
        if reply.isEmpty { return .absent }
        guard let text = String(data: reply, encoding: .utf8) else { return .unknown }
        let lines = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        guard lines.contains("\"Label\" = \"\(name)\";"),
              lines.contains("\"Program\" = \"/usr/bin/caffeinate\";"),
              let i = lines.firstIndex(of: "\"ProgramArguments\" = ("),
              lines.dropFirst(i + 1).starts(with: ["\"/usr/bin/caffeinate\";", "\"-di\";", ");"])
        else { return .unknown }
        let prefix = "\"PID\" = "
        let records = lines.filter { $0.hasPrefix("\"PID\"") }
        if records.isEmpty { return .exited }
        guard records.count == 1, let line = records.first, line.hasPrefix(prefix), line.last == ";",
              let pid = pid_t(line.dropFirst(prefix.count).dropLast()), pid > 1,
              let identity = birth(pid) else { return .unknown }
        return .running(identity)
    }

    private static func birth(_ pid: pid_t) -> Birth? {
        var info = proc_bsdinfo()
        let n = Int32(MemoryLayout.size(ofValue: info))
        var path = [CChar](repeating: 0, count: 4 * Int(PATH_MAX))
        guard pid > 1, proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, n) == n,
              info.pbi_uid == getuid(), info.pbi_ppid == 1, info.pbi_start_tvsec > 0,
              proc_pidpath(pid, &path, UInt32(path.count)) > 0,
              path.withUnsafeBufferPointer({ String(cString: $0.baseAddress!) }) == "/usr/bin/caffeinate"
        else { return nil }
        return Birth(pid, info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec)
    }

    private static func holding(_ token: Birth) -> Bool? {
        guard birth(token.pid) == token else { return false }
        var data: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&data) == kIOReturnSuccess,
              let byPID = data?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return nil }
        let owned = byPID[NSNumber(value: token.pid)] ?? []
        let active = Set(owned.compactMap { entry -> String? in
            guard (entry["AssertLevel"] as? Int ?? 0) > 0 else { return nil }
            return entry["AssertType"] as? String
        })
        return active.contains("PreventUserIdleDisplaySleep") && active.contains("PreventUserIdleSystemSleep")
    }
}
