import HalcyonAppearance
import HalcyonUI
import SwiftUI

struct AppearancePage: View {
    let model: Preferences
    let ink: Inks
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            PageHeading(title: "Appearance")
            Text("SUITE PALETTE").captionInk(ink)
            HStack(spacing: 12) {
                ForEach(DesktopTheme.allCases, id: \.self) { theme in
                    let active = model.theme == theme
                    let palette = theme.colors
                    Button {
                        if !active { model.onChoose?(theme) }
                    } label: {
                        VStack(alignment: .leading, spacing: 0) {
                            ZStack(alignment: .bottomLeading) {
                                Paper(theme: theme)
                                VStack(spacing: 0) {
                                    if let art = RooftopsArt.image(.title, theme: theme) {
                                        GeometryReader { bounds in
                                            Image(nsImage: art).resizable().scaledToFill()
                                                .frame(width: bounds.size.width, height: 30).clipped()
                                                .background(Color(ink: theme.rooftops.header))
                                        }.frame(height: 30)
                                    }
                                    Spacer(minLength: 0)
                                }.clipped()
                                HStack(spacing: 6) {
                                    ForEach([palette.blue, palette.green, palette.peach, palette.lavender], id: \.self) { c in
                                        Rectangle().fill(Color(ink: c)).frame(width: 23, height: 11)
                                    }
                                }.padding(14)
                            }
                            .frame(height: 105).clipped().accessibilityHidden(true)
                            HStack(spacing: 6) {
                                Text(theme.name).lineLimit(1).minimumScaleFactor(0.86)
                                Spacer(minLength: 0)
                                if active { Image(systemName: "checkmark").foregroundStyle(ink.accent) }
                            }
                            .padding(.horizontal, 12).frame(height: 40)
                            .font(.system(size: 13.5, weight: .medium))
                        }
                        .frame(maxWidth: .infinity)
                        .background(ink.track)
                        .overlay { Rectangle().strokeBorder(active ? ink.accent : ink.line, lineWidth: active ? 2 : 0.75) }
                        .contentShape(Rectangle())
                    }
                    .accessibilityAddTraits(active ? [.isSelected] : [])
                    .buttonStyle(.plain)
                }
            }
            Text("Changes apply immediately across Halcyon. Your wallpaper stays as it is.")
                .font(.system(size: 13)).foregroundStyle(ink.subtle)
            HStack(spacing: 18) {
                Rectangle().fill(ink.track)
                    .overlay { if model.outlined { Rectangle().strokeBorder(
                        LinearGradient(colors: [ink.accent, Color(ink: ink.theme.colors.lavender)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 2) } }
                    .frame(width: 56, height: 38).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Focused window outline").font(.system(size: 15, weight: .medium))
                    Text("Mark the active window without changing its size.")
                        .font(.system(size: 13)).foregroundStyle(ink.subtle)
                }
                Spacer()
                Toggle("Focused window outline", isOn: Binding(get: { model.outlined }, set: { model.onOutline?($0) }))
                    .labelsHidden().toggleStyle(.switch)
            }
            .padding(16).engraved(ink)
            if let note = model.appearanceMessage { Text(note).foregroundStyle(ink.warning) }
            Spacer(minLength: 0)
        }
    }
}

struct CapturePage: View {
    let model: Preferences
    let ink: Inks
    private func label(_ length: ClipLength) -> String {
        length.seconds < 60 ? "\(length.seconds) s" : "\(length.seconds / 60) min"
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            PageHeading(title: "Capture")
            Text("CLIPPING").captionInk(ink)
            HStack(spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Clip length").font(.system(size: 15, weight: .medium))
                    Text("How much of the recent past a saved clip covers.")
                        .font(.system(size: 13)).foregroundStyle(ink.subtle)
                }
                Spacer()
                Picker("Clip length", selection: Binding(get: { model.clip }, set: { model.onClip?($0) })) {
                    ForEach(ClipLength.allCases, id: \.self) { Text(label($0)).tag($0) }
                }
                .labelsHidden().pickerStyle(.segmented).frame(width: 250)
            }
            .padding(16).engraved(ink)
            Text("While clipping is on, Capture keeps one display and the Mac’s sound in memory. Your microphone is included only after you choose Add mic on the bar’s clip card. Only a saved clip is written, to Movies/Recordings. Locking, sleeping or turning it off clears the rest.")
                .font(.system(size: 13)).foregroundStyle(ink.subtle).fixedSize(horizontal: false, vertical: true)
            if let note = model.clipMessage { Text(note).foregroundStyle(ink.warning) }
            Spacer(minLength: 0)
        }
    }
}

struct DesktopPage: View {
    let model: Preferences
    let ink: Inks
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            PageHeading(title: "Workspaces")
            Text("PROFILE LAYOUT").captionInk(ink)
            VStack(alignment: .leading, spacing: 14) {
                ForEach(model.banks.indices, id: \.self) { i in
                    HStack(spacing: 7) {
                        Text("Bank \(i + 1)").font(.system(size: 13, weight: .medium))
                            .frame(width: 58, alignment: .leading)
                        ForEach(model.banks[i], id: \.self) { slot in
                            Text(String(slot)).monospacedDigit().frame(maxWidth: .infinity, minHeight: 33)
                                .background(ink.face.opacity(0.8))
                        }
                    }
                }
            }
            .padding(16).engraved(ink)
            Text("Every bank remains available when fewer displays are connected.")
                .foregroundStyle(ink.subtle).font(.system(size: 13))
            VStack(spacing: 17) {
                value("Focus follows pointer", model.focusFollowsPointer ? "On" : "Off")
                value("Move pointer across displays on switch", model.cursorFollowsWorkspace ? "On" : "Off")
            }.padding(16).engraved(ink)
            Text("Read-only settings from the active profile.").foregroundStyle(ink.subtle).font(.system(size: 13))
            Spacer(minLength: 0)
        }
    }
    private func value(_ name: String, _ text: String) -> some View {
        HStack { Text(name); Spacer(); Text(text).foregroundStyle(ink.accent).monospacedDigit() }
    }
}

struct ActivityPage: View {
    let model: Preferences
    let ink: Inks
    @State private var issues = false
    var body: some View {
        let notes = model.recent.filter { !issues || $0.issue }
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                PageHeading(title: "Activity")
                Spacer()
                Toggle("Issues only", isOn: $issues).toggleStyle(.switch).controlSize(.small)
            }
            Text("RECENT EVENTS").captionInk(ink)
            if let message = model.activityMessage {
                Text(message).foregroundStyle(ink.warning)
            } else if notes.isEmpty {
                Text(issues ? "No issues in recent events." : "No recent events.").foregroundStyle(ink.subtle)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(notes) { note in
                            HStack(alignment: .center, spacing: 12) {
                                Image(systemName: note.issue ? "exclamationmark.triangle" : "circle.fill")
                                    .font(.system(size: note.issue ? 13 : 5))
                                    .frame(width: 14).foregroundStyle(note.issue ? ink.warning : ink.accent)
                                Text(note.app).foregroundStyle(ink.subtle).frame(width: 120, alignment: .leading)
                                Text(note.title).fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                                Text(note.time).monospacedDigit().foregroundStyle(ink.subtle)
                            }
                            .font(.system(size: 13)).padding(.horizontal, 14).padding(.vertical, 12)
                            .accessibilityElement(children: .combine)
                            Rectangle().fill(ink.line.opacity(0.4)).frame(height: 1)
                        }
                    }
                }.engraved(ink)
            }
            Spacer(minLength: 0)
        }
    }
}
