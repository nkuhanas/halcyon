import DesktopProfile
import PointerPolicy
import SwiftUI

struct Inputs: View {
    let model: Preferences
    let ink: Inks
    private var selected: Int { model.selected }
    private var rules: [PointerRule] { model.draft.defaults }
    private var blocked: Bool { model.saving || model.conflict }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                PageHeading(title: "Mouse & trackpad")
                Spacer()
                if model.canRetry {
                    Button("Retry Input") { model.retry() }.buttonStyle(Press(ink: ink))
                        .help("Ask Input to reapply the saved rules and check wheel access")
                }
                if model.status?.wheel == .needsAccess {
                    Button("Accessibility…") { model.onAccess?() }.buttonStyle(Press(ink: ink))
                }
            }
            if rules.indices.contains(selected) {
                picker
                tuning(rules[selected], model.draft.values[selected])
                HStack(spacing: 8) {
                    Image(systemName: "info.circle")
                    Text(model.deviceMessage).fixedSize(horizontal: false, vertical: true)
                }
                .font(.system(size: 12.5)).foregroundStyle(ink.subtle)
                .accessibilityElement(children: .combine)
                testArea
                actions
            } else {
                Text("This profile has no managed pointing devices.").foregroundStyle(ink.subtle)
                if let message = model.message { Text(message).foregroundStyle(ink.warning) }
                Spacer()
            }
        }
    }

    @ViewBuilder
    private var picker: some View {
        if rules.count > 3 {
            HStack {
                Picker("Device", selection: Binding(get: { model.selected }, set: { model.selected = $0 })) {
                    ForEach(rules.indices, id: \.self) { index in
                        Text(rules[index].name).tag(index)
                    }
                }
                state(selected)
            }
        } else {
            HStack(spacing: 9) {
                ForEach(rules.indices, id: \.self) { index in
                    let active = selected == index
                    Button {
                        model.selected = index
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: rules[index].device.kind == .builtInTrackpad ? "rectangle" : "computermouse")
                                .font(.system(size: 19)).frame(width: 22)
                                .foregroundStyle(active ? ink.accent : ink.subtle)
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 4) {
                                    Text(rules[index].name).lineLimit(1).truncationMode(.middle)
                                        .font(.system(size: 13.5, weight: .semibold))
                                    if model.draft.values[index] != model.saved.values[index] {
                                        Circle().fill(ink.warning).frame(width: 5, height: 5)
                                            .accessibilityLabel("Unsaved")
                                    }
                                }
                                state(index)
                            }
                        }
                        .padding(.horizontal, 13).frame(maxWidth: .infinity, minHeight: 61, alignment: .leading)
                        .background(active ? ink.face.opacity(0.8) : ink.track.opacity(0.64))
                        .overlay { Rectangle().strokeBorder(active ? ink.accent : ink.line.opacity(0.65)) }
                        .overlay(alignment: .bottom) {
                            if active { Rectangle().fill(ink.accent).frame(height: 2.5) }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(rules[index].name)
                    .accessibilityAddTraits(active ? [.isSelected] : [])
                }
            }
        }
    }

    private func state(_ index: Int) -> some View {
        let device = model.state(index)
        let (label, color) = switch device {
        case .offline: ("Disconnected", ink.subtle)
        case .verified: ("Connected", ink.good)
        case .ambiguous: ("Ambiguous", ink.warning)
        case .unconfirmed: ("Unconfirmed", ink.warning)
        case .refused: ("Check settings", ink.warning)
        case .paused: ("Paused", ink.warning)
        case nil: ("Unknown", ink.subtle)
        }
        return HStack(spacing: 6) {
            Circle().fill(color).frame(width: 5, height: 5)
            Text(label).font(.system(size: 11.5)).foregroundStyle(ink.subtle)
        }.lineLimit(1)
    }

    private func tuning(_ rule: PointerRule, _ value: PointerTuning) -> some View {
        let i = selected
        let trackpad = rule.device.kind == .builtInTrackpad
        return VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text(trackpad ? "BUILT-IN TRACKPAD" : rule.device.kind == .usbMouse ? "USB MOUSE" : "BLUETOOTH MOUSE")
                    .captionInk(ink)
                Spacer()
                Button("Profile defaults") { model.edit(i) { $0 = rule.tuning } }
                    .buttonStyle(.plain).foregroundStyle(ink.accent).font(.system(size: 12.5))
                    .disabled(value == rule.tuning)
                    .help("Restore this device’s original settings in your draft")
            }
            if let speed = value.speed {
                adjustment("Tracking speed", value: speed, range: 1...100) { speed in
                    model.edit(i) { $0.speed = speed }
                }
            }
            adjustment(trackpad ? "Tracking speed" : "Acceleration", value: value.acceleration, range: 0...300) { amount in
                model.edit(i) { $0.acceleration = amount }
            }
            if trackpad {
                Text("Scroll direction and gestures follow macOS.")
                    .font(.system(size: 13)).foregroundStyle(ink.subtle)
            } else {
                HStack {
                    Text("Reverse vertical scrolling")
                    Spacer()
                    Toggle("Reverse vertical scrolling", isOn: Binding(get: { value.reverseVertical },
                           set: { reversed in model.edit(i) { $0.reverseVertical = reversed } }))
                        .labelsHidden().toggleStyle(.switch).controlSize(.small)
                }
            }
        }
        .font(.system(size: 14))
        .disabled(blocked).padding(.vertical, 15).padding(.horizontal, 17).engraved(ink)
    }

    private func adjustment(_ label: String, value: Int, range: ClosedRange<Int>,
                            set: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 16) {
            Text(label).frame(width: 128, alignment: .leading)
            Slider(value: Binding(get: { Double(value) }, set: { set(Int($0.rounded())) }),
                   in: Double(range.lowerBound)...Double(range.upperBound)) {
                Text(label)
            }.labelsHidden().accessibilityValue(formatted(value))
            Text(formatted(value)).monospacedDigit().foregroundStyle(ink.accent)
                .frame(width: 41, alignment: .trailing)
        }
    }

    private func formatted(_ value: Int) -> String { String(format: "%.2f", Double(value) / 100) }

    private var testArea: some View {
        ZStack(alignment: .leading) {
            VStack(alignment: .leading, spacing: 5) {
                Text("TEST AREA").captionInk(ink)
                Text("Move or scroll here to try the applied settings.")
                    .foregroundStyle(ink.subtle).font(.system(size: 13))
            }
            .padding(.leading, 17).allowsHitTesting(false)
            Playground(theme: model.theme)
        }
        .frame(maxWidth: .infinity, minHeight: 60, maxHeight: .infinity, alignment: .leading)
        .clipped().engraved(ink)
    }

    @ViewBuilder private var actions: some View {
        HStack(spacing: 12) {
            let count = model.changes
            let description = count == 1 ? "1 device edited" : "\(count) devices edited"
            Text(model.message ?? (model.dirty ? description : ""))
                .font(.system(size: 12.5)).lineLimit(2)
                .foregroundStyle(model.conflict ? ink.warning : ink.subtle)
            Spacer(minLength: 0)
            if model.conflict {
                Button("Discard & reload") { model.revert(); model.onReload?() }.buttonStyle(Press(ink: ink))
            } else {
                Button("Revert") { model.revert() }
                    .buttonStyle(Press(ink: ink, quiet: true)).disabled(!model.dirty || blocked)
                Button(model.saving ? "Saving…" : "Apply changes") { model.submit() }
                    .keyboardShortcut("s").buttonStyle(Press(ink: ink, primary: true)).disabled(!model.canSave)
            }
        }
        .frame(minHeight: 32)
    }
}
