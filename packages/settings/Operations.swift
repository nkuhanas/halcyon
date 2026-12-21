import Foundation
import Observation
import SwiftUI

/// What the Operations page shows, parsed from halcyond's replies off the main thread.
/// A stale capacity window shows as unknown, never as a precise remainder.
package struct OperationsSnapshot: Equatable, Sendable {
    package struct Account: Equatable, Sendable {
        package let context, id, vendor, kind, reason: String
        package let admits: Bool
        package let windows: [String]
    }
    package struct Escalation: Equatable, Sendable {
        package let id, kind, subject, detail, raised: String
        package let answers: [Answer]
    }
    package struct Answer: Equatable, Sendable {
        package let label, value: String
    }
    package struct Session: Equatable, Sendable {
        package let id, scope, agent: String
        package let attached, waiting: Bool
    }
    package struct Delegation: Equatable, Sendable {
        package let id, holder, ops, scopes: String
        package let revision: Int
        package let live: Bool
    }
    package struct Job: Equatable, Sendable {
        package let id, state, scope, outcome: String
    }

    package var daemon: String
    package var accounts: [Account]
    package var escalations: [Escalation]
    package var sessions: [Session]
    package var delegations: [Delegation]
    package var jobs: [Job]

    /// Builds the page from `status`, `capacity.show`, `escalations.list`, `sessions.list`, `delegations.list` and `jobs.list`.
    package static func parse(status: [String: Any], capacity: [String: Any], escalations: [String: Any], sessions: [String: Any],
                              delegations: [String: Any], jobs: [String: Any], now: Double) -> OperationsSnapshot {
        func text(_ value: Any?) -> String {
            switch value {
            case let string as String: string
            case let number as NSNumber: number.stringValue
            default: "—"
            }
        }
        func name(_ path: Any?) -> String { URL(filePath: text(path)).lastPathComponent }
        func age(_ seconds: Double) -> String {
            let s = max(0, Int(seconds))
            return s < 60 ? "\(s)s" : s < 3600 ? "\(s / 60)m" : s < 86400 ? "\(s / 3600)h" : "\(s / 86400)d"
        }
        let daemon = "halcyond \(text(status["version"])) · \(text(status["machine"])) · pid \(text(status["pid"]))"
        let limits = capacity["accounts"] as? [[String: Any]] ?? []
        var accounts: [Account] = []
        for (context, value) in (status["contexts"] as? [String: Any] ?? [:]).sorted(by: { $0.key < $1.key }) {
            for account in (value as? [String: Any])?["accounts"] as? [[String: Any]] ?? [] {
                let id = text(account["id"])
                let limit = limits.first { text($0["context"]) == context && text($0["account"]) == id }
                let windows = (limit?["basis"] as? [[String: Any]] ?? []).map { window -> String in
                    let seconds = (window["age"] as? NSNumber)?.doubleValue ?? .infinity
                    let label = text(window["window"])
                    guard seconds <= 600 else { return "\(label) unknown · report \(seconds.isFinite ? age(seconds) : "missing") old" }
                    let used = (window["used"] as? NSNumber).map { " \(Int($0.doubleValue))%" } ?? ""
                    return "\(label) \(text(window["state"]))\(used) · \(age(seconds)) old"
                }
                accounts.append(Account(context: context, id: id, vendor: text(account["vendor"]), kind: text(account["kind"]),
                                        reason: limit.map { text($0["reason"]) } ?? "no capacity reading",
                                        admits: limit?["admit"] as? Bool ?? false, windows: windows.isEmpty ? ["no report yet"] : windows))
            }
        }
        let open = (escalations["escalations"] as? [[String: Any]] ?? []).map { row -> Escalation in
            let kind = text(row["kind"])
            let detail = row["detail"] as? [String: Any] ?? [:]
            let summary: String = switch kind {
            case "approval": text((detail["detail"] as? [String: Any])?["command"] ?? detail["method"])
            case "session-waiting": text(detail["message"])
            case "delegation-blocked": text(detail["reason"])
            default: (detail["error"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? kind.replacingOccurrences(of: "-", with: " ")
            }
            let answers: [Answer] = switch kind {
            case "approval": [Answer(label: "Accept", value: "accept"), Answer(label: "Decline", value: "decline")]
            case "session-waiting", "delegation-blocked": [Answer(label: "Dismiss", value: "dismiss")]
            default: [Answer(label: "Retry", value: "retry"), Answer(label: "Cancel", value: "cancel")]
            }
            let subject = row["job"] is String ? text(row["job"]) : row["session"] is String ? text(row["session"]) : text(row["context"])
            return Escalation(id: text(row["id"]), kind: kind, subject: subject, detail: summary,
                              raised: age(now - ((row["created_at"] as? NSNumber)?.doubleValue ?? now)) + " ago", answers: answers)
        }
        return OperationsSnapshot(
            daemon: daemon, accounts: accounts, escalations: open,
            sessions: (sessions["sessions"] as? [[String: Any]] ?? []).map {
                Session(id: text($0["id"]), scope: name($0["scope"]), agent: $0["host"] as? String ?? $0["account"] as? String ?? text($0["agent"]),
                        attached: $0["attached"] as? Bool ?? false, waiting: $0["waiting"] as? Bool ?? false)
            },
            delegations: (delegations["delegations"] as? [[String: Any]] ?? []).map {
                Delegation(id: text($0["id"]), holder: text($0["holder"]), ops: text($0["ops"]), scopes: text($0["scopes"]),
                           revision: ($0["revision"] as? NSNumber)?.intValue ?? 0, live: ($0["revoked"] as? NSNumber)?.intValue != 1)
            },
            jobs: (jobs["jobs"] as? [[String: Any]] ?? []).prefix(12).map {
                Job(id: text($0["id"]), state: text($0["state"]), scope: name($0["scope"]), outcome: text($0["outcome"]))
            })
    }
}

/// UI-only state. The host talks to halcyond; no socket call originates in a view.
@MainActor @Observable
package final class OperationsModel {
    /// nil when halcyond has not answered.
    package var snapshot: OperationsSnapshot?
    /// The last refresh failed while an earlier snapshot is still shown.
    package var stale = false
    package var message: String?
    package var busy = false

    package enum Action { case refresh, answer(id: String, answer: String) }
    @ObservationIgnored package var send: ((Action) -> Void)?
}

struct OperationsPage: View {
    let model: OperationsModel
    let ink: Inks

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                PageHeading(title: "Operations")
                Spacer()
                Button("Refresh") { model.send?(.refresh) }
                    .buttonStyle(Press(ink: ink, quiet: true)).help("Ask halcyond again")
            }
            HStack(spacing: 7) {
                Circle().fill(model.snapshot != nil && !model.stale ? ink.good : ink.warning).frame(width: 6, height: 6)
                Text(model.snapshot.map { model.stale ? "Unavailable · showing the last reading · \($0.daemon)" : $0.daemon }
                     ?? "halcyond is not running")
                    .font(.system(size: 12.5)).foregroundStyle(ink.subtle).lineLimit(1)
            }
            if let snapshot = model.snapshot {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        escalations(snapshot.escalations)
                        accounts(snapshot.accounts)
                        section("SESSIONS", empty: "No live sessions.", snapshot.sessions.map { s in
                            row([s.scope, s.agent, s.attached ? "attached" : "detached"], warn: s.waiting ? "waiting for input" : nil)
                        })
                        section("RECENT JOBS", empty: "No recent jobs.", snapshot.jobs.map { j in
                            row([j.id, j.state, j.scope], note: j.outcome, warn: ["failed", "waiting"].contains(j.state) ? j.state : nil)
                        })
                        section("DELEGATIONS", empty: "No delegations. Issue them with `halcyon delegation issue`.", snapshot.delegations.map { d in
                            row([d.holder, "r\(d.revision)", d.live ? "live" : "revoked"], note: "\(d.ops) · \(d.scopes)")
                        })
                    }
                }
            } else {
                Text("Start it with its LaunchAgent, or run `halcyon status` in a terminal.")
                    .font(.system(size: 12.5)).foregroundStyle(ink.subtle)
            }
            if let message = model.message {
                Text(message).font(.system(size: 12)).foregroundStyle(ink.warning).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .onAppear { model.send?(.refresh) }
        .disabled(model.busy)
    }

    private func escalations(_ items: [OperationsSnapshot.Escalation]) -> some View {
        section("WAITING ON YOU", empty: "Nothing is waiting.", items.map { item in
            AnyView(HStack(spacing: 10) {
                Image(systemName: "exclamationmark.bubble").foregroundStyle(ink.warning).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(item.kind.replacingOccurrences(of: "-", with: " ")) · \(item.subject)").font(.system(size: 13, weight: .medium))
                    Text("\(item.detail) · \(item.raised)").font(.system(size: 12)).foregroundStyle(ink.subtle).lineLimit(1)
                }
                Spacer(minLength: 6)
                ForEach(item.answers, id: \.value) { answer in
                    Button(answer.label) { model.send?(.answer(id: item.id, answer: answer.value)) }
                        .buttonStyle(Press(ink: ink, primary: answer.value == "accept"))
                }
            }.accessibilityElement(children: .contain))
        })
    }

    private func accounts(_ items: [OperationsSnapshot.Account]) -> some View {
        section("ACCOUNTS", empty: "No accounts. Add them with `halcyon account add`.", items.map { a in
            AnyView(VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text("\(a.context) / \(a.id)").font(.system(size: 13, weight: .medium))
                    Text("\(a.vendor) · \(a.kind)").font(.system(size: 12)).foregroundStyle(ink.subtle)
                    Spacer()
                    Text(a.admits ? "admits background work" : "holds background work")
                        .font(.system(size: 12)).foregroundStyle(a.admits ? ink.good : ink.warning)
                }
                Text((a.windows + [a.reason]).joined(separator: " · ")).font(.system(size: 12)).foregroundStyle(ink.subtle).lineLimit(2)
            }.accessibilityElement(children: .combine))
        })
    }

    private func row(_ columns: [String], note: String? = nil, warn: String? = nil) -> AnyView {
        AnyView(HStack(spacing: 12) {
            ForEach(Array(columns.enumerated()), id: \.offset) { index, column in
                Text(column).font(.system(size: 13, weight: index == 0 ? .medium : .regular))
                    .foregroundStyle(index == 0 ? ink.text : ink.subtle).lineLimit(1)
            }
            if let note { Text(note).font(.system(size: 12)).foregroundStyle(ink.subtle).lineLimit(1) }
            Spacer(minLength: 0)
            if let warn { Text(warn).font(.system(size: 12)).foregroundStyle(ink.warning) }
        }.accessibilityElement(children: .combine))
    }

    private func section(_ title: String, empty: String, _ rows: [AnyView]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).captionInk(ink)
            VStack(alignment: .leading, spacing: 0) {
                if rows.isEmpty {
                    Text(empty).font(.system(size: 12.5)).foregroundStyle(ink.subtle).padding(12)
                }
                ForEach(rows.indices, id: \.self) { index in
                    rows[index].padding(.horizontal, 12).padding(.vertical, 9)
                    if index < rows.count - 1 { Rectangle().fill(ink.line.opacity(0.4)).frame(height: 1) }
                }
            }.frame(maxWidth: .infinity, alignment: .leading).engraved(ink)
        }
    }
}
