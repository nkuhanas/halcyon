import HalcyonAppearance
import HalcyonUI
import SwiftUI

/// This surface is shared with the offscreen qualification host. No device,
/// profile, workspace or journal access originates in a view.
@MainActor
package struct SettingsSheet: View {
    let model: Preferences
    private var ink: Inks { Inks(theme: model.theme) }
    package static let initial = CGSize(width: 890, height: 588)
    package static let minimum = CGSize(width: 810, height: 540)

    package init(_ model: Preferences) { self.model = model }

    package var body: some View {
        VStack(spacing: 0) {
            title
            HStack(spacing: 0) {
                sidebar
                Rectangle().fill(ink.line.opacity(0.6)).frame(width: 1)
                VStack(alignment: .leading, spacing: 0) {
                    switch model.section {
                    case .input: Inputs(model: model, ink: ink)
                    case .keyboard: KeyboardPage(model: model.keyboard, ink: ink)
                    case .appearance: AppearancePage(model: model, ink: ink)
                    case .desktop: DesktopPage(model: model, ink: ink)
                    case .activity: ActivityPage(model: model, ink: ink)
                    case .files: FilesPage(files: model.files, ink: ink)
                    case .power: PowerPage(model: model.services, ink: ink)
                    case .clipboard: ClipboardPage(model: model.services, ink: ink)
                    case .system: SystemPage(model: model.services, ink: ink)
                    case .operations: OperationsPage(model: model.operations, ink: ink)
                    case .capture: CapturePage(model: model, ink: ink)
                    }
                }
                .padding(.horizontal, 28).padding(.vertical, 20)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .frame(minWidth: Self.minimum.width, minHeight: Self.minimum.height)
        .foregroundStyle(ink.text)
        .tint(ink.accent)
        .background { Paper(theme: model.theme).allowsHitTesting(false) }
        .background(ink.base)
        .environment(\.colorScheme, model.theme == .ivory ? .light : .dark)
        .ignoresSafeArea()
    }

    private var title: some View {
        HStack(spacing: 16) {
            Text("HALCYON").font(.system(size: 11.5, weight: .semibold)).tracking(3.2)
            Rectangle().opacity(0.45).frame(width: 1, height: 17)
            Text("Settings").font(.system(size: 22, weight: .medium)).tracking(0.4)
            Spacer()
        }
        .foregroundStyle(Color(ink: model.theme.rooftops.headerText))
        .padding(.leading, 88)
        .frame(height: 64)
        .background {
            if let art = RooftopsArt.image(.title, theme: model.theme) {
                Image(nsImage: art).resizable().accessibilityHidden(true)
            }
        }
        .background(Color(ink: model.theme.rooftops.header))
        .overlay(alignment: .bottom) { Rectangle().fill(ink.line).frame(height: 1) }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Section.allCases, id: \.self) { page in
                let active = model.section == page
                Button {
                    model.section = page
                } label: {
                    HStack(spacing: 9) {
                        if active {
                            PointerMark(theme: model.theme).frame(width: 24, height: 24).padding(.horizontal, -3.5)
                                .allowsHitTesting(false).accessibilityHidden(true)
                        } else {
                            Image(systemName: page.icon).frame(width: 17)
                        }
                        Text(page.rawValue).font(.system(size: 13.5, weight: active ? .semibold : .regular))
                        Spacer(minLength: 0)
                        if (page == .input && model.dirty) || (page == .keyboard && model.keyboard.dirty) {
                            Circle().fill(ink.warning).frame(width: 6, height: 6).accessibilityLabel("Unsaved")
                        }
                    }
                    .padding(.leading, 13).padding(.trailing, 10).frame(height: 33)
                    .foregroundStyle(active ? ink.accent : ink.text)
                    .background(active ? ink.face.opacity(0.60) : .clear)
                    .overlay(alignment: .leading) {
                        if active { Rectangle().fill(ink.accent).frame(width: 2.5) }
                    }
                    .contentShape(Rectangle())
                }
                .accessibilityAddTraits(active ? [.isSelected] : [])
                .buttonStyle(.plain)
                .keyboardShortcut(page.number.map { KeyboardShortcut(KeyEquivalent(Character("\($0)")), modifiers: .command) })
                .help(page.number.map { "\(page.rawValue)  ⌘\($0)" } ?? page.rawValue)
            }
            Spacer()
            Rectangle().fill(ink.line.opacity(0.6)).frame(height: 1)
            HStack(spacing: 7) {
                Circle().fill(model.serviceOK ? ink.good : ink.warning).frame(width: 6, height: 6)
                Text(model.serviceLabel).font(.system(size: 12, weight: .medium))
                Spacer()
                Button { model.onReload?() } label: {
                    Image(systemName: "arrow.clockwise").frame(width: 21, height: 22)
                }
                .buttonStyle(.plain).help("Refresh status  ⌘R")
                .accessibilityLabel("Refresh status").keyboardShortcut("r")
            }
            .padding(.horizontal, 5).padding(.top, 6)
        }
        .padding(.horizontal, 13).padding(.vertical, 20)
        .frame(width: 181)
        .background(ink.track.opacity(0.56))
    }
}

struct PageHeading: View {
    let title: String
    var body: some View {
        Text(title).font(.system(size: 24, weight: .medium)).tracking(0.35)
            .accessibilityAddTraits(.isHeader)
    }
}
