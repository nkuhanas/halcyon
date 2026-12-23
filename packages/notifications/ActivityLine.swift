import Foundation
import HalcyonActivity

/// The journal accepts enums, numbers and fixed-size correlation identifiers.
/// Render local copy here so a producer can never label a control or choose an action.
package struct ActivityLine: Equatable, Sendable {
    package let id: Int64
    package let row: ActivityRow
    package var item: ActivityItem { row.item }
    package var issue: Bool { item.level != .info }

    package init(_ entry: Journal.Entry) {
        self.id = entry.id
        self.row = entry.row
    }

    /// Keep routine handshakes in the diagnostic log. A screenshot has one
    /// human receipt even though its short-lived helper also starts and exits.
    var routine: Bool {
        guard !issue else { return false }
        switch item.event {
        case .started: return true
        case .ready, .stopped: return item.app == .capture
        default: return false
        }
    }

    package var product: String {
        switch item.app {
        case .wm: "Window Manager"
        case .input: "Input"
        case .settings: "Settings"
        case .files: "Files"
        case .bar: "Bar"
        case .capture: "Capture"
        case .preview: "Preview"
        case .shadow: "Shadow"
        case .observer: "Observer"
        case .profile: "Profile"
        case .activity: "Activity"
        case .operations: "Operations"
        case .media: "Media"
        }
    }

    var symbol: String {
        if item.level == .crash { return "exclamationmark.octagon" }
        if item.level == .error { return "xmark.circle" }
        if issue { return "exclamationmark.triangle" }
        if repaired { return "checkmark.circle" }
        switch item.event {
        case .imageSaved: return "photo"
        case .videoSaved, .recordingStarted, .recordingStopped, .clippingStarted, .clippingStopped: return "video.fill"
        case .gifSaved: return "rectangle.stack"
        case .accessGranted: return "checkmark.shield"
        case .selectionCancelled: return "xmark"
        default: break
        }
        switch item.app {
        case .wm, .shadow: return "macwindow.on.rectangle"
        case .capture: return "viewfinder"
        case .bar: return "menubar.rectangle"
        case .input: return "computermouse"
        case .settings: return "gearshape"
        case .files: return "folder"
        case .operations: return "person.2.badge.gearshape"
        case .media: return "pencil.and.outline"
        default: return "info.circle"
        }
    }

    var repaired: Bool {
        item.reason == .repaired || item.event == .recovered || item.event == .holdCleared
    }

    package var title: String {
        if item.level == .crash { return "\(product) crashed" }
        switch item.event {
        case .started: return "Started"
        case .ready: return "Ready"
        case .stopped: return "Stopped"
        case .failed: return "\(product) failed"
        case .interrupted: return "Session interrupted"
        case .retrying: return "Waiting to retry"
        case .recovered: return "Session recovered"
        case .holdCleared: return "Placement hold cleared"
        case .requestHeld: return "Request withheld"
        case .launchWithheld: return "Launch withheld"
        case .placementHeld: return "Placement on hold"
        case .adjusted:
            if item.app == .settings { return "Pointer preferences saved" }
            return item.app == .input ? "Pointer settings updated" : "Layout adjusted"
        case .restored: return "Previous layout restored"
        case .checkpoint: return repaired ? "Workspace saving restored" : "Workspace state couldn’t be saved"
        case .floatingOrder: return "Floating order unconfirmed"
        case .windowReleased: return "Window left unmanaged"
        case .workspaceFeed: return repaired ? "Workspace updates restored" : "Workspace data is stale"
        case .displayGuard: return repaired ? "Display sleep policy restored" : "Sleep policy unconfirmed"
        case .controlFailed: return "Control change unconfirmed"
        case .topologyChanged: return "Displays changed"
        case .applicationStart: return "App launch failed"
        case .panelExit: return "Bar panel exited"
        case .accessNeeded: return "Permission needed"
        case .accessGranted: return "Permission granted"
        case .selectionCancelled: return "Selection cancelled"
        case .recordingStarted: return "Recording started"
        case .recordingStopped: return "Recording stopped"
        case .clippingStarted: return "Clipping on"
        case .clippingStopped: return "Clipping off"
        case .unverifiedAudio: return "Audio track unverified"
        case .imageSaved: return "Screenshot saved"
        case .videoSaved: return "Recording saved"
        case .gifSaved: return "GIF saved"
        case .exportFailed: return "Export failed"
        case .interruptedFile: return "Interrupted file needs review"
        case .actionFailed: return "Action failed"
        case .observerStarted: return "Observation started"
        case .observerStopped: return "Observation ended"
        case .observationGap: return "Observation gap"
        case .observationPartial: return "Partial observation"
        case .dropped: return "Some activity is missing"
        case .report: return "Crash report received"
        case .jobStarted: return "Agent job started"
        case .jobEnded: return issue ? "Agent job needs attention" : "Agent job ended"
        case .escalationRaised: return "An agent is waiting on you"
        case .limitChanged: return "Agent usage limit changed"
        }
    }

    var detail: String {
        let reason: String = switch item.reason {
        case .none, .repaired: ""
        case .screenRecording: "Screen Recording"
        case .storage: "Storage unavailable"
        case .writerCrash: "Window writer exited"
        case .unresponsive: "App isn’t responding"
        case .unconfirmedClose: "Close unconfirmed"
        case .missingVisibility: "Visibility unknown"
        case .remoteInput: "Remote input active"
        case .frameMismatch: "Window frame differed"
        case .clipboard: "Clipboard update failed"
        case .stale: "Waiting for an update"
        case .timeout, .writeTimeout: "Timed out"
        case .superseded: "Newer request"
        case .signal: "Fatal signal"
        case .unknown: "Reason unknown"
        default: item.reason.rawValue.reduce(into: "") { text, character in
                if character.isUppercase { text.append(" ") }
                text.append(text.isEmpty ? character.uppercased() : character.lowercased())
            }
        }
        var components = [product]
        if item.count > 1 { components.append("×\(item.count)") }
        if !reason.isEmpty { components.append(reason) }
        return components.joined(separator: "  ·  ")
    }
}
