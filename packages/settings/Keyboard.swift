import Foundation
import KeyboardPolicy
import Observation
import PointerPolicy
import SwiftUI

@MainActor @Observable
package final class KeyboardEditor {
    struct Row: Identifiable {
        let id: String
        let title: String
        let shortcuts: [String]
        let changed: Bool
    }

    package private(set) var saved: KeyboardPreferences?
    package private(set) var draft: KeyboardPreferences?
    package var report: KeyboardReport?
    package var saving = false
    package var conflict = false
    package var message: String?
    package var selected: String?
    private(set) var rows: [Row] = []
    @ObservationIgnored package var save: ((KeyboardPreferences) -> Void)?
    package var dirty: Bool { draft?.replacements != saved?.replacements }
    var editable: Bool { !saving && !conflict }

    package func receive(_ value: KeyboardPreferences?) {
        guard !saving else { return }
        if dirty {
            conflict = saved != value
            if conflict { message = "The keyboard profile changed. Revert before editing." }
            return
        }
        if saved != value || conflict {
            saved = value
            draft = value
            selected = nil
            message = nil
            conflict = false
            rebuild()
        }
    }

    package func choose(_ action: String) {
        guard editable, rows.contains(where: { $0.id == action }) else { return }
        message = nil
        guard let previous = selected else { selected = action; return }
        selected = nil
        guard previous != action else { return }
        do {
            try draft?.swap(previous, action)
            rebuild()
            message = "Swapped \(Self.title(previous)) and \(Self.title(action))."
        } catch { message = "Those shortcuts cannot be exchanged." }
    }

    package func revert() {
        guard !saving else { return }
        draft = saved
        selected = nil
        message = nil
        rebuild()
    }

    package func defaults() {
        guard editable else { return }
        draft?.reset()
        selected = nil
        message = nil
        rebuild()
    }

    package func submit() {
        guard editable, dirty, let draft, let save else { return }
        saving = true
        selected = nil
        save(draft)
    }

    package func finish(_ result: KeyboardPreferences?) {
        saving = false
        if let result {
            saved = result
            draft = result
            rebuild()
            message = "Keyboard shortcuts saved."
        } else {
            conflict = true
            message = "Couldn’t save. Revert and refresh to check the profile."
        }
    }

    var status: String {
        guard let report else { return "Input offline" }
        switch report.mode {
        case .ready:
            if !report.connected { return "WM disconnected" }
            if report.stream { return report.remote ? "Remote control" : "Local control" }
            return report.devices == 1 ? "1 keyboard connected" : "\(report.devices) keyboards connected"
        case .inactive: return "Native keys off"
        case .preparing: return "Checking keyboard"
        case .suspended: return "Session paused"
        case .unavailable: return "Device lookup unavailable"
        case .access: return "Accessibility required"
        case .mapping: return "Hardware mapping failed"
        case .unrecognized: return "Existing mapping preserved"
        case .invalid: return "Check keyboard profile"
        case .bypass: return "Ordinary keys"
        case .interrupted: return "Filter interrupted"
        case .waiting: return "Waiting for a keyboard"
        }
    }

    var live: Bool { report?.mode == .ready && report?.connected == true }

    static func title(_ action: String) -> String {
        let parts = action.split(separator: ".")
        let tail = String(parts.last ?? "")
        switch parts.dropLast().joined(separator: ".") {
        case "wm.workspace": return "Workspace " + tail
        case "wm.send": return "Send to workspace " + tail
        case "wm.move": return "Move " + tail
        case "wm.nudge": return "Nudge float " + tail
        case "wm.focus": return "Focus " + tail
        case "wm.app": return "Open " + tail.capitalized
        case "wm.launcher": return tail == "windows" ? "Switch windows" : "Open launcher"
        case "wm.window":
            return ["close":"Close window", "float":"Toggle floating", "solo":"Toggle solo",
                    "fullscreen":"Toggle fullscreen"][tail] ?? tail.capitalized
        case "capture":
            return ["full":"Capture display", "still":"Capture selection", "gif":"Record GIF",
                    "video":"Toggle recording", "stop":"Stop recording", "clip":"Save clip",
                    "clipToggle":"Toggle clipping"][tail] ?? tail.capitalized
        default: return action
        }
    }

    private func rebuild() {
        guard let draft else { rows = []; return }
        let map = draft.current
        let roles = Dictionary(grouping: map.rules.filter { $0.emit.hasPrefix("hold.") }, by: \.emit)
        let names = ["caps":"Caps", "leftCommand":"⌘", "rightCommand":"⌘", "leftOption":"⌥",
                     "rightOption":"⌥", "fn":"Fn", "shift":"⇧", "option":"⌥", "return":"↵", "print":"Print"]
        func label(_ value: String) -> String { names[value] ?? value.uppercased() }
        var choices: [String: [String]] = [:]
        for rule in map.rules {
            var prefix: [String] = []
            for layer in rule.active ?? [] {
                if let role = roles["hold." + layer.rawValue]?.first?.keys.first { prefix.append(label(role.name)) }
            }
            prefix += (rule.require ?? []).map { label($0.rawValue) }
            for key in rule.keys {
                let value = (prefix + [label(key.name)]).joined(separator: " ")
                if choices[rule.emit]?.contains(value) != true { choices[rule.emit, default: []].append(value) }
            }
        }
        rows = draft.actions.map { action in
            let changed = draft.replacements[action] != saved?.replacements[action]
            return Row(id: action, title: Self.title(action), shortcuts: choices[action] ?? [], changed: changed)
        }
    }
}

struct KeyboardPage: View {
    let model: KeyboardEditor
    let ink: Inks
    @State private var search = ""

    private var matches: [KeyboardEditor.Row] {
        if search.isEmpty { return model.rows }
        return model.rows.filter { row in
            row.title.localizedStandardContains(search) || row.shortcuts.joined(separator: " ").localizedStandardContains(search)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 8) {
                PageHeading(title: "Keyboard")
                Spacer()
                Circle().fill(model.live ? ink.good : ink.warning).frame(width: 6, height: 6)
                Text(model.status).font(.system(size: 12.5, weight: .medium))
            }
            if let draft = model.draft {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(ink.subtle)
                    TextField("Find an action or shortcut", text: $search)
                        .textFieldStyle(.plain).accessibilityLabel("Filter shortcuts")
                    if !search.isEmpty {
                        Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).accessibilityLabel("Clear filter")
                    }
                    Text("\(matches.count) actions").foregroundStyle(ink.subtle).font(.system(size: 12))
                }
                .font(.system(size: 14)).padding(.horizontal, 13).frame(height: 36).engraved(ink)
                HStack {
                    if let first = model.selected {
                        Text("Swap \(KeyboardEditor.title(first)) with…").lineLimit(1)
                        Spacer()
                        Button("Cancel") { model.selected = nil }.buttonStyle(.plain).underline()
                    } else {
                        Text("Select two actions to swap all their shortcuts.").foregroundStyle(ink.subtle)
                        Spacer()
                        Text("PHYSICAL KEYS").captionInk(ink)
                    }
                }
                .font(.system(size: 13))
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(matches) { row in shortcut(row) }
                        if matches.isEmpty {
                            Text("No matching shortcuts").foregroundStyle(ink.subtle).padding()
                        }
                    }
                }.engraved(ink)
                HStack(spacing: 9) {
                    Image(systemName: "keyboard").foregroundStyle(ink.subtle)
                    Text(model.message ?? (model.conflict ? "Refresh the active profile before editing."
                        : "Both Shift keys + Esc turns off keyboard remapping."))
                        .foregroundStyle(model.conflict ? ink.warning : ink.subtle)
                        .lineLimit(2)
                }
                .font(.system(size: 12.5)).frame(minHeight: 18)
                HStack(spacing: 8) {
                    Button("Profile defaults") { model.defaults() }
                        .disabled(!model.editable || draft.replacements.isEmpty).buttonStyle(Press(ink: ink, quiet: true))
                    Spacer(minLength: 4)
                    Button("Revert") { model.revert() }
                        .disabled(model.saving || !model.dirty).buttonStyle(Press(ink: ink))
                    Button(model.saving ? "Applying…" : "Apply changes") { model.submit() }
                        .disabled(!model.editable || !model.dirty).buttonStyle(Press(ink: ink, primary: true))
                }
            } else {
                Text(model.message ?? "No keyboard map is installed for this profile.").foregroundStyle(ink.subtle)
                Spacer(minLength: 0)
            }
        }
    }

    private func shortcut(_ row: KeyboardEditor.Row) -> some View {
        let selected = row.id == model.selected
        return Button { model.choose(row.id) } label: {
            HStack(spacing: 8) {
                if selected {
                    Image(systemName: "arrow.left.arrow.right").font(.system(size: 12.5, weight: .semibold))
                }
                Text(row.title).font(.system(size: 13.5, weight: selected ? .semibold : .medium))
                if row.changed {
                    Circle().fill(selected ? ink.inverse : ink.good).frame(width: 6, height: 6).accessibilityLabel("Changed")
                }
                Spacer(minLength: 2)
                ForEach(row.shortcuts, id: \.self) { label in
                    Text(label).font(.system(size: 12.5, weight: .medium, design: .monospaced))
                        .padding(.horizontal, 8).frame(minWidth: 40, minHeight: 23)
                        .background(selected ? ink.inverse.opacity(0.09) : ink.face)
                        .overlay { Rectangle().strokeBorder((selected ? ink.inverse : ink.line).opacity(0.62), lineWidth: 0.75) }
                }
            }
            .foregroundStyle(selected ? ink.inverse : ink.text)
            .padding(.horizontal, 14).frame(height: 40)
            .background(selected ? ink.accent : Color.clear)
            .overlay(alignment: .bottom) { Rectangle().fill(ink.line.opacity(0.35)).frame(height: 0.75) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!model.editable)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
