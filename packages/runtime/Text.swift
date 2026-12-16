import DesktopCore
import LocalSystem

extension Reply {
    package var text: String {
        if let error { return "halcyon · \(action.rawValue) · \(error.rawValue)" }
        if let catalog {
            var lines = ["Halcyon · \(catalog.profile) · read only · schema \(schema)"]
            for action in catalog.actions {
                let args = action.arguments.map(\.usage).joined(separator: " ")
                lines.append(
                    "\(action.id)\(action.requiresSession ? " (session)" : "")   \(action.summary)  \(args)")
            }
            lines.append(
                "Requires \(catalog.permissions.joined(separator: ", ")) · \(catalog.readLimit) reads · \(catalog.waitingLimit) waiting · \(catalog.streamLimit) streams or leases"
            )
            lines.append(
                "Batch · \(catalog.batchLimit) reads · \(catalog.batchLifetimeSeconds)s total · \(catalog.batchIdleSeconds)s idle"
            )
            lines.append(catalog.watchContract)
            lines.append("AeroSpace · " + catalog.observation + " · " + catalog.membership)
            return lines.joined(separator: "\n")
        }
        let state = quality?.rawValue ?? "unknown"
        let via = source?.rawValue ?? "unknown"
        let version = backendVersion.map { " \($0)" } ?? ""
        let revisionLabel = revision.map { " · revision \($0)" } ?? ""
        let prefix = event.map { "\($0.rawValue) · " } ?? ""
        var lines = [
            "\(prefix)Halcyon · \(state) · \(origin.rawValue) · \(via)\(version)\(revisionLabel)"
        ]
        if let event {
            if let cursor { lines.append("Cursor \(cursor)") }
            if let gapReason { lines.append("Resync · \(gapReason.rawValue)") }
            if event == .end || event == .gap { return lines.joined(separator: "\n") }
        }
        if let states = fieldStates {
            lines.append(
                states.map { s in
                    let age = s.ageNs.map { "\($0/ms)ms" } ?? "—"
                    let reason = s.reason.map { "/\($0.rawValue)" } ?? ""
                    return "\(s.field.rawValue) \(s.quality.rawValue)\(reason) \(age)"
                }.joined(separator: " · "))
        }
        if let coverage {
            let span = coverage.latestReadSpanNs.map { "\($0/ms)ms" } ?? "unknown"
            lines.append(
                "Coverage \(coverage.verifiedFacets.count)/\(Facet.allCases.count) · read span \(span) · configured owner slots \(coverage.expectedOwnerSlots)"
            )
        }
        if let health {
            let q = health.operations
            lines += [
                "Feed \(health.link.rawValue) · epoch \(epoch ?? 0) · refreshing \(refreshing == true) · gaps \(health.sourceGaps)",
                "Reads \(health.refreshes) · coalesced \(health.coalesced) · last provider \(health.cost.providerNs/ms)ms · refresh \((refreshNs ?? 0)/ms)ms",
                "Connections \(health.connections) · watches \(health.watches) · batches \(health.leases) · gaps \(health.clientGaps) · queued bytes \(health.bufferedBytes)",
                "Timed out \(health.timedOutClients) · refused \(health.refusedConnections) · peer denials \(health.rejectedPeers) · terminal \(q.terminal) · undelivered \(q.undelivered)",
                "Offered \(q.offered) · admitted \(q.admitted) · rejected \(q.rejected) · completed \(q.completed) · cancelled \(q.cancelled) · unresolved \(q.unresolved)",
            ]
            if health.retiring { lines.append("Waiting for provider cleanup before reconnect") }
            if health.circuitOpen {
                lines.append("Automatic retries paused · use --fresh for a bounded retry")
            }
            if let usage = health.responder {
                lines.append(
                    "Responder · physical \(usage.physicalBytes/1024) KiB · RSS \(usage.residentBytes/1024) KiB · CPU \(usage.cpuNs/ms)ms · interrupts \(usage.interrupts)"
                )
            }
            if let reason = health.lastFailure { lines.append("Latest failure · \(reason.rawValue)") }
        }
        if let journal {
            if historyTruncated == true { lines.append("Earlier revisions outside explanation window") }
            if journal.isEmpty { lines.append("No observed transitions") }
            for item in journal {
                lines.append(
                    "r\(item.revision) · \(item.change.rawValue) · \(item.reason?.rawValue ?? "ok") · \(item.attribution)"
                )
            }
        }
        if workspaces == nil && (action == .snapshot || action == .status || event == .seed) {
            lines.append("Workspace evidence unavailable · occupancy unknown")
            if let focus { lines.append("Focus hint " + focus.rawValue) }
        }
        if let workspaces {
            if state != "verified" {
                lines.append("Unverified fields show last-known values where available.")
            }
            let visible = workspaces.filter { $0.visible == true }.map(\.id.rawValue)
            lines.append(
                "Focused \(focus?.rawValue ?? "—") · visible \(visible.joined(separator:", ")) · displays \(displays?.count ?? 0)"
            )
            if coverage?.windowUniverse == "focusHintOnly" {
                lines.append(
                    "Partial inventory · ~ published count · ? unknown · w indicates a focus candidate")
            }
            if let banks {
                lines.append(banks.map { "\($0.role.rawValue) \($0.state)" }.joined(separator: " · "))
            }
            if workspaces.contains(where: { $0.visible == nil }) {
                lines.append("Visibility unknown on displays without a visible workspace report.")
            }
            let owner = workspaces.filter { $0.kind == .owner }
            let known = owner.compactMap(\.occupied)
            let reported = owner.compactMap(\.reportedOccupied)
            var occupancy = "unknown"
            if !owner.isEmpty && known.count == owner.count {
                occupancy = String(known.reduce(0, +))
            } else if !owner.isEmpty && reported.count == owner.count {
                occupancy = "~" + String(reported.reduce(0, +))
            }
            lines.append(
                "Owner slots \(owner.count) · other \(workspaces.count-owner.count) · occupancy \(occupancy)")
            if action == .snapshot {
                for screen in displays ?? [] {
                    lines.append(
                        "\(screen.id)  \(screen.builtIn ? "built-in":"external")  \(screen.width)×\(screen.height) at \(screen.x),\(screen.y)\(screen.main ? " main":"")"
                    )
                }
                let members = Dictionary(grouping: windows ?? reportedWindows ?? [], by: \.workspace)
                for row in workspaces {
                    let children = (members[row.id] ?? []).map {
                        "w\($0.generation)"
                    }.joined(separator: ",")
                    lines.append(
                        "\(row.id.rawValue) \(row.kind.rawValue)  \(row.display ?? "—")  \(row.visible == true ? "visible" : row.visible == nil ? "?" : "—")  \(row.occupied.map(String.init) ?? row.reportedOccupied.map { "~" + String($0) } ?? "?")  \(children)"
                    )
                }
            }
        }
        return lines.joined(separator: "\n")
    }
}
