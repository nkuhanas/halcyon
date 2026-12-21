import HalcyonActivity

/// Reduce cumulative receipts in the guardian. No disk or extra work on
/// the writer, no per-key log, and no duplicate incident on each heartbeat.
enum WMDiagnostics {
    static func update(_ sample: WriterReceipt, after prior: WriterReceipt?) {
        let refused = (sample.refusals?.count ?? 0) - (prior?.refusals?.count ?? 0)
        if refused > 0, let last = sample.refusals?.last {
            Activity.record(.warning, .requestHeld, Cause(rawValue: last.rawValue) ?? .unknown, count: refused)
        }
        let withheld = (sample.launches.withheld ?? 0) - (prior?.launches.withheld ?? 0)
        if withheld > 0, let last = sample.launches.lastWithheld {
            Activity.record(.warning, .launchWithheld, Cause(rawValue: last.rawValue) ?? .unknown, count: withheld)
        }
        let held = sample.heldArrivals ?? 0
        let previous = prior?.heldArrivals ?? 0
        if held > previous {
            Activity.record(.warning, .placementHeld, .unconfirmed, count: held - previous)
        } else if previous > 0 && held == 0 {
            // A held surface may have closed. Never imply it was placed.
            Activity.record(.info, .holdCleared)
        }
        if sample.checkpointFailed == true && prior?.checkpointFailed != true {
            Activity.record(.error, .checkpoint, .storage)
        } else if sample.checkpointFailed == false && prior?.checkpointFailed == true {
            Activity.record(.info, .checkpoint, .repaired)
        }
        let released = (sample.releasedLive ?? 0) - (prior?.releasedLive ?? 0)
        if released > 0 { Activity.record(.warning, .windowReleased, .inventory, count: released) }
        let floating = (sample.floating?.unconfirmed ?? 0) - (prior?.floating?.unconfirmed ?? 0)
        if floating > 0 { Activity.record(.warning, .floatingOrder, .unconfirmed, count: floating) }
        let close = (sample.closes?.unresolved ?? 0) - (prior?.closes?.unresolved ?? 0)
        if close > 0 { Activity.record(.warning, .requestHeld, .unconfirmedClose, count: close) }
        guard let current = sample.recovery else { return }
        if prior?.recovery?.gaps == nil, let gaps = current.gaps {
            for gap in gaps {
                let cause = Cause(rawValue: gap.reason.rawValue) ?? .inventory
                Activity.record(.warning, .observationPartial, cause, count: gap.count)
            }
        }
        let rejoined = (current.rejoined ?? 0) - (prior?.recovery?.rejoined ?? 0)
        if rejoined > 0 { Activity.record(.info, .recovered, .inventory, count: rejoined) }
        let reason = current.lastIssue.flatMap { Cause(rawValue: $0.rawValue) } ?? .unknown
        let restored = current.restored - (prior?.recovery?.restored ?? 0)
        if restored > 0 { Activity.record(.warning, .restored, reason, count: restored) }
        let adjusted = current.constrainedArrivals - (prior?.recovery?.constrainedArrivals ?? 0)
            + (current.fittedSplits ?? 0) - (prior?.recovery?.fittedSplits ?? 0)
            + (current.keptTiles ?? 0) - (prior?.recovery?.keptTiles ?? 0)
        if adjusted > 0 { Activity.record(.info, .adjusted, reason, count: adjusted) }
        let resumed = current.resumed - (prior?.recovery?.resumed ?? 0)
        if resumed > 0 { Activity.record(.info, .recovered, reason, count: resumed) }
    }
}
