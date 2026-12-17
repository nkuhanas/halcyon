import Foundation
import Observation
import SuiteModel
import SwiftUI

@MainActor @Observable
package final class ServicePages {
    package var machine: MachineReading?
    package var clipboard: ClipboardReading?
    package var now: UInt64 = 0
    package var message: String?
    package var busy = false
    @ObservationIgnored package var visit: ((Section) -> Void)?
    @ObservationIgnored package var request: ((MachineAction) -> Void)?
    @ObservationIgnored package var command: ((ClipboardAction) -> Void)?
    @ObservationIgnored package var privacy: (() -> Void)?
    @ObservationIgnored package var reload: (() -> Void)?
}

private struct Header: View {
    let title: String
    let model: ServicePages
    let ink: Inks

    var body: some View {
        HStack {
            PageHeading(title: title)
            Spacer()
            Button("Refresh") { model.reload?() }
                .buttonStyle(Press(ink: ink, quiet: true)).help("Refresh readings  ⌘R")
        }
    }
}

private struct Hint: View {
    let text: String
    let ink: Inks
    var warning = false

    var body: some View {
        Text(text).font(.system(size: 12.5)).foregroundStyle(warning ? ink.warning : ink.subtle)
            .fixedSize(horizontal: false, vertical: true).lineSpacing(2)
    }
}

struct PowerPage: View {
    let model: ServicePages
    let ink: Inks
    @State private var duration = DurationChoice.hour

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Header(title: "Power", model: model, ink: ink)
            if let state = model.machine?.power {
                let fresh = state.fresh(at: model.now)
                HStack(spacing: 14) {
                    Image(systemName: state.systemHeld ? "sun.max" : "moon.stars")
                        .font(.system(size: 24)).foregroundStyle(ink.accent)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(fresh || state.state == .unmanaged ? state.summary : "Waiting for a current reading")
                            .font(.system(size: 16, weight: .medium))
                        Hint(text: fresh ? state.batteryLine : "Power source unavailable", ink: ink)
                    }
                    Spacer()
                    if fresh, let percent = state.percent {
                        Gauge(value: Double(percent), in: 0...100) { Text("Battery") }
                            .gaugeStyle(.linearCapacity).tint(ink.good).frame(width: 95)
                    }
                }.padding(15).engraved(ink)

                VStack(alignment: .leading, spacing: 12) {
                    Text("KEEP AWAKE").captionInk(ink)
                    if let hold = state.hold {
                        HStack {
                            Text(state.timer(at: model.now)).font(.system(size: 15, weight: .medium))
                            Spacer()
                            Button("End timer") { model.request?(.endHold(hold.id)) }
                                .buttonStyle(Press(ink: ink, primary: true))
                        }
                        Hint(text: "Ending a timer leaves the sleep setting below unchanged.", ink: ink)
                    } else {
                        HStack(spacing: 6) {
                            ForEach(DurationChoice.allCases, id: \.self) { value in
                                Button(label(value)) { duration = value }
                                    .buttonStyle(Press(ink: ink, primary: value == duration))
                                    .accessibilityAddTraits(value == duration ? [.isSelected] : [])
                            }
                        }
                        HStack(spacing: 8) {
                            Button("Mac only") { model.request?(.keepAwake(.system, duration)) }
                                .buttonStyle(Press(ink: ink))
                            Button("Mac + display") { model.request?(.keepAwake(.display, duration)) }
                                .buttonStyle(Press(ink: ink))
                        }
                        .disabled(!fresh || state.disabled != false || state.change == .working)
                        Hint(text: state.disabled == true ? "Timers are available when normal sleep is on."
                             : "Mac only lets your screen sleep. Both timers end if the bar quits.", ink: ink)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(14).engraved(ink)
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("SYSTEM SLEEP").captionInk(ink)
                        Hint(text: "Changing this setting affects lid behavior and may require administrator approval.",
                             ink: ink)
                    }
                    Spacer()
                    Button(state.change == .working ? "Waiting…" : state.disabled == true
                        ? "Allow sleep" : "Disable sleep") {
                        if let expected = state.disabled { model.request?(.setSleepDisabled(expected: expected)) }
                    }.buttonStyle(Press(ink: ink)).disabled(!fresh || state.disabled == nil || state.change == .working)
                }
                .padding(.horizontal, 4)
                if let message = model.message ?? failure(state.change) {
                    Hint(text: message, ink: ink, warning: true)
                }
            } else { Hint(text: model.message ?? "Connecting to the bar…", ink: ink) }
            Spacer(minLength: 0)
        }
        .disabled(model.busy)
    }

    private func label(_ value: DurationChoice) -> String {
        switch value {
        case .quarterHour: "15 min"
        case .hour: "1 hour"
        case .fourHours: "4 hours"
        case .untilStopped: "Until stopped"
        }
    }
}

private func failure(_ result: ServiceResult) -> String? {
    switch result {
    case .refused: "Cancelled or denied."
    case .unavailable: "Service unavailable."
    case .unconfirmed: "Couldn’t verify the result."
    case .changed: "The target changed. Refresh and try again."
    case .idle, .working, .confirmed: nil
    }
}

struct ClipboardPage: View {
    let model: ServicePages
    let ink: Inks

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Header(title: "Clipboard", model: model, ink: ink)
            if let state = model.clipboard {
                let active = state.mode == .active
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(active ? "History on for this login" : "Clipboard history")
                            .font(.system(size: 15, weight: .medium))
                        Hint(text: "Up to 24 text or file copies for 15 minutes. Clears on lock, sleep or quit.", ink: ink)
                    }
                    Spacer()
                    Button(active ? "Turn off" : state.mode == .restricted ? "Try again" : "Enable") {
                        model.command?(.remember(!active))
                    }.buttonStyle(Press(ink: ink, primary: !active))
                        .disabled(state.mode == .requesting || state.mode == .paused)
                }.padding(14).engraved(ink)

                if active {
                    HStack {
                        Text("RECENT  ·  \(state.count)").captionInk(ink)
                        Spacer()
                        Button("Clear history") { model.command?(.clear(generation: state.generation)) }
                            .buttonStyle(Press(ink: ink, quiet: true)).disabled(state.recent.isEmpty)
                    }
                    if state.recent.isEmpty {
                        Hint(text: "Your next eligible copy will appear here.", ink: ink)
                        Spacer()
                    } else {
                        ScrollView {
                            LazyVStack(spacing: 3) {
                                ForEach(state.recent) { item in row(item) }
                            }
                        }
                    }
                } else {
                    VStack(alignment: .leading, spacing: 9) {
                        Text("YAZI").captionInk(ink)
                        Hint(text: "Yank with y to copy files and paths. Use your usual paste shortcut in a browser’s Open dialog. History can stay off.", ink: ink)
                    }.padding(.vertical, 4)
                    if state.mode == .restricted {
                        Hint(text: "In System Settings, allow Halcyon Input to paste from other apps, then choose Try again.",
                             ink: ink, warning: true)
                        Button("Open Privacy & Security") { model.privacy?() }.buttonStyle(Press(ink: ink))
                    } else if state.mode == .requesting {
                        Hint(text: "Waiting for macOS clipboard access…", ink: ink)
                    } else {
                        Hint(text: "Enabling history may ask for macOS paste access. Restoring a copy never pastes into an app.", ink: ink)
                    }
                    Spacer(minLength: 0)
                }
                if let note = model.message ?? failure(state.fileResult) {
                    Hint(text: note, ink: ink, warning: model.message == nil)
                }
                Hint(text: "Marked secrets are skipped. Unmarked passwords can still appear here.", ink: ink)
            } else {
                Hint(text: model.message ?? "Connecting to Input…", ink: ink)
                Spacer()
            }
        }.disabled(model.busy)
    }

    private func row(_ item: ClipPreview) -> some View {
        HStack(spacing: 8) {
            Image(systemName: item.count == 0 ? "text.alignleft" : "doc.on.doc")
                .foregroundStyle(ink.accent).frame(width: 18)
            Text(verbatim: item.label).font(.system(size: 13)).lineLimit(1)
            if item.count > 1 { Text("+\(item.count - 1)").foregroundStyle(ink.subtle) }
            Spacer(minLength: 0)
            Button("Copy") { model.command?(.restore(item.id)) }
                .buttonStyle(Press(ink: ink)).help("Copy locally without pasting")
            Button { model.command?(.forget(item.id)) } label: {
                Image(systemName: "xmark").frame(width: 12)
            }.buttonStyle(Press(ink: ink, quiet: true)).accessibilityLabel("Remove from history")
        }.padding(.leading, 10).padding(.vertical, 5).engraved(ink)
    }
}

struct SystemPage: View {
    let model: ServicePages
    let ink: Inks
    @State private var confirmation: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Header(title: "System", model: model, ink: ink)
            if let system = model.machine?.system {
                let key = system.planID
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("CONNECTION").captionInk(ink)
                        Spacer()
                        Text(network(system))
                            .font(.system(size: 13, weight: .medium)).foregroundStyle(ink.accent)
                    }
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(tunnel(system)).font(.system(size: 15, weight: .medium))
                            Hint(text: failure(system.restoring) ?? match(system), ink: ink,
                                 warning: failure(system.restoring) != nil || system.exitMatches == false)
                        }
                        Spacer()
                        if let key, system.canRestore {
                            Button(system.restoring == .working ? "Checking…" : "Restore VPN") { confirmation = key }
                                .buttonStyle(Press(ink: ink)).disabled(system.restoring == .working)
                                .alert("Restore the exit node and route settings?", isPresented: Binding(
                                    get: { confirmation == key }, set: { if !$0 { confirmation = nil } }
                                )) {
                                    Button("Cancel", role: .cancel) {}
                                    Button("Restore") { model.request?(.restoreNetwork(plan: key)) }
                                } message: { Text("This can briefly interrupt network connections.") }
                        }
                    }
                }.padding(15).engraved(ink)
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("AT LOGIN").captionInk(ink)
                        Hint(text: system.configured ? system.loginEnabled
                                ? "Start missing apps in the background" + (system.canRestore ? " and restore VPN." : ".")
                                : "Automatic startup is off. Open apps below when needed."
                              : "No startup profile available.", ink: ink)
                    }
                    Spacer()
                    if let key {
                        Button(system.loginEnabled ? "Turn off" : "Enable") {
                            model.request?(.setLogin(plan: key, enabled: !system.loginEnabled))
                        }.buttonStyle(Press(ink: ink))
                    }
                }
                if let key {
                    ScrollView {
                        VStack(spacing: 5) {
                            ForEach(system.apps.indices, id: \.self) { index in
                                row(index, app: system.apps[index], key: key)
                            }
                        }
                    }
                } else { Spacer() }
                Hint(text: model.message ?? failure(system.startup) ?? "Closing an app leaves it closed until you open it or sign in again.",
                     ink: ink, warning: model.message != nil || failure(system.startup) != nil)
            } else {
                Hint(text: model.message ?? "Connecting to the bar…", ink: ink)
                Spacer()
            }
        }.disabled(model.busy)
    }

    private func row(_ index: Int, app: LoginItem, key: UUID) -> some View {
        HStack(spacing: 10) {
            Circle().fill(app.running ? ink.good : ink.subtle).frame(width: 6, height: 6)
            Text(app.label).font(.system(size: 14, weight: .medium)).lineLimit(1)
            Spacer()
            Text(app.running ? "Running" : failure(app.result) ?? "Closed")
                .font(.system(size: 12)).foregroundStyle(ink.subtle)
            Button(app.result == .working ? "Opening…" : "Open") { model.request?(.launch(plan: key, index: index)) }
                .buttonStyle(Press(ink: ink)).disabled(app.running || app.result == .working)
                .help("Open in the background")
        }.padding(.horizontal, 14).padding(.vertical, 9).engraved(ink)
    }

    private func network(_ system: SystemReading) -> String {
        guard recent(system.networkSample, seconds: 40) else { return "Link unknown" }
        switch system.network {
        case .wifi: return "Wi-Fi"
        case .ethernet: return "Ethernet"
        case .offline: return "Offline"
        case .unknown: return "Link unknown"
        }
    }

    private func tunnel(_ system: SystemReading) -> String {
        guard recent(system.tunnelSample, seconds: 32) else { return "VPN status unavailable" }
        switch system.tunnel {
        case .exitOnline: return "Tailscale exit node online"
        case .exitOffline: return "Tailscale exit node offline"
        case .connected: return "Tailscale connected without an exit node"
        case .offline: return "Tailscale offline"
        case .unknown: return "VPN status unavailable"
        }
    }

    private func match(_ system: SystemReading) -> String {
        if recent(system.tunnelSample, seconds: 32), let match = system.exitMatches {
            return match ? "Matches your profile. Public IP unchecked." : "Different from your profile."
        }
        return "Local status only. Public IP unchecked."
    }

    private func recent(_ stamp: UInt64, seconds: UInt64) -> Bool {
        stamp > 0 && model.now >= stamp && model.now - stamp < seconds * 1_000_000_000
    }
}
