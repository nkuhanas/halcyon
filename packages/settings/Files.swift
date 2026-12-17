import Observation
import SwiftUI

/// UI-only state. No sample paths, application handles or file contents
/// enter a Settings view. An explicit Apply is separate from choosing a row.
@MainActor @Observable
package final class FilePreferences {
    package var installed = false
    package var folders = "Checking…"
    package var handlesFolders = false
    package var revealsInYazi = false
    package var externalViewer = false
    package var reuse = true
    package var busy = false
    package var kind: String?
    package var current: String?
    package var candidates: [String] = []
    package var selected: Int?
    package var message: String?
    package var problem = false
    package var canApply: Bool {
        guard !busy, let selected, candidates.indices.contains(selected) else { return false }
        return candidates[selected] != current
    }

    package enum Action { case refresh, folders(Bool), viewer(Bool), reuse(Bool), choose, apply, browse, downloads, finder }
    @ObservationIgnored package var send: ((Action) -> Void)?

    package func changed(_ message: String?, problem: Bool = false) {
        self.problem = problem
        self.message = message
    }
}

struct FilesPage: View {
    @Bindable var files: FilePreferences
    let ink: Inks
    private var note: String {
        files.reuse ? "A different folder opens in a new tab." : "Each request opens a fresh Yazi window."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                PageHeading(title: "Files")
                Spacer()
                Button { files.send?(.downloads) } label: {
                    Label("Downloads", systemImage: "arrow.down.to.line")
                }.buttonStyle(Press(ink: ink)).disabled(!files.installed).help("Browse Downloads in Yazi")
                Button { files.send?(.browse) } label: {
                    Label("Open Folder…", systemImage: "folder")
                }.buttonStyle(Press(ink: ink, primary: true)).disabled(!files.installed).help("Choose a folder to open in Yazi")
            }
            Text("FOLDERS").captionInk(ink)
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 12) {
                    Image(systemName: "folder").font(.system(size: 21)).foregroundStyle(ink.accent)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(files.folders).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                        hint("Default folder app for this Mac")
                    }
                    Spacer(minLength: 4)
                    Button(files.handlesFolders ? "Use Finder" : "Use Halcyon Files") {
                        files.send?(.folders(!files.handlesFolders))
                    }.buttonStyle(Press(ink: ink)).disabled(!files.installed && !files.handlesFolders)
                }
                Rectangle().fill(ink.line.opacity(0.6)).frame(height: 1)
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Route “Show in Finder” to Yazi").font(.system(size: 13.5, weight: .medium))
                        hint(files.externalViewer ? "Another file viewer is configured." : "For apps that use the Mac’s default file viewer.")
                    }
                    Spacer()
                    Toggle("Route Show in Finder to Yazi", isOn: Binding(
                        get: { files.revealsInYazi }, set: { files.send?(.viewer($0)) }
                    )).labelsHidden().toggleStyle(.switch).controlSize(.small)
                    .disabled(files.externalViewer || (!files.installed && !files.revealsInYazi))
                }
                Rectangle().fill(ink.line.opacity(0.6)).frame(height: 1)
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Reuse Yazi on this workspace").font(.system(size: 13.5, weight: .medium))
                        hint(note)
                    }
                    Spacer()
                    Toggle("Reuse Yazi on this workspace", isOn: Binding(
                        get: { files.reuse }, set: { files.send?(.reuse($0)) }
                    )).labelsHidden().toggleStyle(.switch).controlSize(.small)
                }
            }.padding(13).engraved(ink)

            Text("FILE TYPES").captionInk(ink)
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(files.kind ?? "Choose a sample file").font(.system(size: 14, weight: .medium)).lineLimit(1)
                        hint(files.kind == nil ? "See which app opens files of this type." : "Opens with " + (files.current ?? "no default"))
                    }
                    Spacer(minLength: 6)
                    Button(files.kind == nil ? "Choose file…" : "Change file…") {
                        files.send?(.choose)
                    }.buttonStyle(Press(ink: ink))
                }
                if files.kind != nil {
                    HStack {
                        Picker("Open with", selection: $files.selected) {
                            Text("Select an app").tag(Optional<Int>.none)
                            ForEach(files.candidates.indices, id: \.self) { index in
                                Text(files.candidates[index]).tag(Optional(index))
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        .disabled(files.candidates.isEmpty)
                        Button("Set Default") { files.send?(.apply) }
                            .buttonStyle(Press(ink: ink, primary: true)).disabled(!files.canApply)
                    }
                }
            }.padding(13).engraved(ink)
            Spacer(minLength: 0)
            HStack(spacing: 10) {
                Text(files.message ?? "Open and Save dialogs stay native.")
                    .font(.system(size: 12)).foregroundStyle(files.problem ? ink.warning : ink.subtle)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Open Finder") { files.send?(.finder) }
                    .buttonStyle(Press(ink: ink, quiet: true)).help("Open Home in Finder once")
            }
        }
        .onAppear { files.send?(.refresh) }
        .disabled(files.busy)
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(ink.subtle).lineLimit(1)
    }
}
