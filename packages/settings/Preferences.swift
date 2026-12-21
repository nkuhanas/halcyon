import DesktopProfile
import Foundation
import HalcyonAppearance
import Observation
import PointerPolicy

package enum Section: String, CaseIterable {
    case input = "Input", keyboard = "Keyboard", appearance = "Appearance", desktop = "Workspaces", activity = "Activity", files = "Files"
    case power = "Power", clipboard = "Clipboard", system = "System", operations = "Operations", capture = "Capture"
    // Keep the existing navigation shortcuts when adding a page. ⌘0 is the tenth and last.
    var number: Int? {
        switch self {
        case .input: 1
        case .appearance: 2
        case .desktop: 3
        case .activity: 4
        case .files: 5
        case .keyboard: 6
        case .power: 7
        case .clipboard: 8
        case .system: 9
        case .operations: 0
        case .capture: nil
        }
    }
    var icon: String {
        switch self {
        case .input: "computermouse"
        case .keyboard: "keyboard"
        case .appearance: "paintpalette"
        case .desktop: "rectangle.split.2x1"
        case .activity: "waveform.path.ecg"
        case .files: "folder"
        case .power: "bolt"
        case .clipboard: "clipboard"
        case .system: "network"
        case .operations: "person.2.badge.gearshape"
        case .capture: "record.circle"
        }
    }
}

package struct ActivityNote: Identifiable, Equatable {
    package let id: Int64
    let app, title, time: String
    let issue: Bool

    package init(id: Int64, app: String, title: String, time: String, issue: Bool) {
        self.id = id
        self.app = app
        self.title = title
        self.time = time
        self.issue = issue
    }
}

/// Pure presentation state. The host supplies already checked values and
/// handles explicit local actions. Device observations never overwrite an edit.
@MainActor @Observable
package final class Preferences {
    package var section: Section = .input {
        didSet { if oldValue != section { services.visit?(section) } }
    }
    package let services = ServicePages()
    package var theme: DesktopTheme
    package var outlined: Bool
    package var clip = ClipLength.standard
    package var clipMessage: String?
    package let banks: [[Int]]
    package let focusFollowsPointer, cursorFollowsWorkspace: Bool
    package let files = FilePreferences()
    package let operations = OperationsModel()
    package let keyboard = KeyboardEditor()
    package var recent: [ActivityNote] = []
    package var activityMessage: String?
    package var appearanceMessage: String?
    package var status: PointerStatus?
    package var selected = 0
    package private(set) var saved: PointerPreferences
    package private(set) var draft: PointerPreferences
    package var saving = false
    package var message: String?
    package var conflict = false

    @ObservationIgnored package var onSave: ((PointerPreferences) -> Void)?
    @ObservationIgnored package var onChoose: ((DesktopTheme) -> Void)?
    @ObservationIgnored package var onOutline: ((Bool) -> Void)?
    @ObservationIgnored package var onClip: ((ClipLength) -> Void)?
    @ObservationIgnored package var onReload: (() -> Void)?
    @ObservationIgnored package var onAccess: (() -> Void)?
    @ObservationIgnored package var onRetry: (() -> Bool)?

    package init(input: PointerPreferences, theme: DesktopTheme, outlined: Bool, banks: [[Int]],
                 focusFollowsPointer: Bool, cursorFollowsWorkspace: Bool) {
        self.draft = input
        self.saved = input
        self.theme = theme
        self.outlined = outlined
        self.banks = banks
        self.focusFollowsPointer = focusFollowsPointer
        self.cursorFollowsWorkspace = cursorFollowsWorkspace
    }

    package var dirty: Bool { draft != saved }
    package var changes: Int { zip(saved.values, draft.values).filter { $0 != $1 }.count }
    package var canSave: Bool { dirty && !saving && !conflict }
    package var ready: Bool { status?.settings == saved.revision && status?.states.count == saved.values.count }

    func state(_ index: Int) -> PointerStatus.State? {
        guard let status, ready, status.states.indices.contains(index) else { return nil }
        return status.states[index]
    }

    package func edit(_ i: Int, change: (inout PointerTuning) -> Void) {
        guard !saving, !conflict, draft.values.indices.contains(i) else { return }
        var target = draft.values[i]
        change(&target)
        do {
            try draft.edit(i, target)
            message = nil
        } catch { message = "That value is outside the supported range." }
    }

    package func revert() {
        guard !saving else { return }
        draft = saved
        message = nil
    }

    package func submit() {
        guard canSave, let onSave else { return }
        saving = true
        onSave(draft)
    }

    package func replace(_ input: PointerPreferences) {
        saved = input
        draft = input
        saving = false
        conflict = false
        if !input.values.indices.contains(selected) { selected = 0 }
        message = nil
    }

    /// Check the saved profile again after a late grant or an interrupted
    /// driver operation. A draft must never become an implicit submission.
    package var canRetry: Bool {
        guard !conflict, !saving, !dirty, let status else { return false }
        switch status.wheel {
        case .interrupted, .needsAccess, .unavailable, .unsupported: return true
        case .ready, .inactive: return state(selected) == .unconfirmed || state(selected) == .refused
        case .paused: return false
        }
    }

    package func retry() {
        guard canRetry, let onRetry else { return }
        message = onRetry() ? "Requested a fresh check." : "Input wasn’t notified."
    }

    package func unavailable(profileChanged: Bool) {
        status = nil
        conflict = true
        message = profileChanged ? "Profile changed. Reopen Settings." : "Couldn’t verify the saved settings."
    }

    var serviceOK: Bool { ready && (status?.wheel == .ready || status?.wheel == .inactive) }

    var serviceLabel: String {
        guard let status else { return "Input offline" }
        switch status.wheel {
        case .needsAccess: return "Access needed"
        case .paused: return "Input paused"
        case .interrupted, .unavailable, .unsupported: return "Check Input"
        default: return ready ? "Input running" : "Updating…"
        }
    }

    var deviceMessage: String {
        if conflict && status == nil { return "Device edits are paused until the saved settings can be read." }
        guard let status else { return "Input is offline. Saved changes wait for the next start." }
        switch status.wheel {
        case .interrupted: return "macOS interrupted the wheel filter. Scrolling passes through."
        case .paused: return "Input is suspended for this session."
        case .unsupported: return "Device lookup unavailable. Wheel direction is unchanged."
        case .unavailable: return "Input could not confirm the current device configuration."
        case .needsAccess: return "Allow Input in Accessibility to reverse the wheel."
        case .ready, .inactive: break
        }
        switch state(selected) {
        case .offline: return "Saved for the next time this device connects."
        case .ambiguous: return "Multiple matches. Disconnect one to apply this rule."
        case .verified: return "macOS confirmed the saved pointer settings."
        case .unconfirmed: return "macOS accepted the change but did not confirm it."
        case .refused: return "macOS refused a setting. Some changes may be partial."
        case .paused: return "Waiting for a stable connection."
        case nil: return "Waiting for the Input service to confirm this profile."
        }
    }
}
