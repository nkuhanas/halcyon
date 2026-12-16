import BarSession
import HalcyonActivity

/// Observe existing panel receipts in the supervisor. No extra provider reads.
struct BarDiagnostics {
    private var previous: Health?
    private var workspaceStale: Bool?
    private var unconfirmed = false

    static func reason(_ error: any Error) -> Cause {
        guard let error = error as? SessionError else { return .unknown }
        switch error {
        case .busy: return .busy
        case .storage: return .storage
        case .incompatible: return .incompatible
        case .notReady: return .notReady
        case .failed: return .failed
        case .recovery: return .recovery
        case .timeout: return .timeout
        case .transport: return .transport
        case .stopped: return .stopped
        }
    }

    mutating func accept(_ observation: Supervisor.Observation) {
        switch observation {
        case .previousLease: Activity.record(.warning, .recovered, .interruptedSession)
        case .fatalSignal: Activity.record(.crash, .panelExit, .signal)
        case .externalSignal: Activity.record(.error, .panelExit, .interrupted)
        case .forcedCleanup: Activity.record(.error, .panelExit, .unresponsive)
        case .exitFailure: Activity.record(.error, .panelExit, .exited)
        case .health(let current):
            defer { previous = current }
            let failures = current.controlFailures - (previous?.controlFailures ?? 0)
            if failures > 0 { Activity.record(.warning, .controlFailed, .unconfirmed, count: failures) }
            guard !current.sleeping else { return }
            if let previous, previous.panels != current.panels { Activity.record(.info, .topologyChanged) }
            let stale = current.banks < current.panels || current.freshCounts < current.panels
            if stale != workspaceStale {
                if stale { Activity.record(.warning, .workspaceFeed, .stale) }
                else if workspaceStale == true { Activity.record(.info, .workspaceFeed, .repaired) }
                workspaceStale = stale
            }
            let failed = current.displayGuard == "unconfirmed"
            if failed != unconfirmed && current.displayGuard != "checking" {
                Activity.record(failed ? .warning : .info, .displayGuard, failed ? .unconfirmed : .repaired)
                unconfirmed = failed
            }
        }
    }
}
