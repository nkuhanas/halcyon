import AppKit
import DesktopProfile
import FileDefaults
import FileSession
import HalcyonActivity
import HalcyonAppearance
import UniformTypeIdentifiers

@main
@MainActor
enum FilesMain {
    static let help = """
    Halcyon Files
      status [--json]            Check Yazi, the folder handler and workspace policy
      browse /folder [--json]    Open in Yazi
      reveal /file [--json]      Hover a file in its parent without opening it
      theme                      Refresh registered Yazi palettes
      handlers [--apply] < plan  Check or apply the default apps a handler plan lists
    Folder registration is separate from installation. Use Halcyon Settings → Files.
    """

    // Refuse to service URL events or run helpers from a stale build in
    // DerivedData, an update staging area or another user's installation.
    private static func lockInstalledApp() throws -> Int32 {
        let app = FileDefaults.bundle
        let file = FileDefaults.home.appendingPathComponent("Library/Application Support/Halcyon/Files/release.lock")
        guard getuid() != 0, geteuid() == getuid(), Bundle.main.bundleIdentifier == DesktopTerminal.filesID,
              Bundle.main.bundleURL.path == app.path, app.resolvingSymlinksInPath().path == app.path,
              file.resolvingSymlinksInPath().path == file.path else { throw FileIssue.storage }
        let fd = open(file.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        var st = stat()
        guard fd >= 0 else { throw FileIssue.storage }
        guard fstat(fd, &st) == 0, st.st_uid == getuid(), st.st_nlink == 1,
              st.st_mode & S_IFMT == S_IFREG, st.st_mode & 0o077 == 0,
              flock(fd, LOCK_SH | LOCK_NB) == 0 else { close(fd); throw FileIssue.busy }
        return fd
    }

    private static func handlers(apply: Bool) -> Never {
        guard let data = try? FileHandle.standardInput.readToEnd(),
              let plan = try? HandlerPlan.decode(data) else {
            print("Invalid handler plan")
            exit(65)
        }
        let report = { (rows: [(app: String, target: HandlerPlan.Target, state: HandlerPlan.State)]) in
            for row in rows where row.state != .current { print("\(row.state.rawValue) · \(row.target.name) · \(row.app)") }
            let count = { (state: HandlerPlan.State) in rows.filter { $0.state == state }.count }
            print("File handlers · \(count(.current)) current · \(count(.change)) to change · \(count(.unavailable)) unavailable"
                  + (count(.refused) > 0 ? " · \(count(.refused)) refused as executable or broad types" : ""))
        }
        let rows = plan.check()
        guard apply else {
            report(rows)
            exit(rows.allSatisfy { $0.state == .current } ? 0 : 1)
        }
        Task { @MainActor in
            do {
                let changed = try await plan.apply()
                print("File handlers · \(changed) changed · \(rows.count) verified")
                exit(0)
            } catch {
                report(plan.check())
                print(error as? FileDefaults.Failure == .unavailable
                      ? "Nothing changed. Install each unavailable app or remove refused entries, then retry."
                      : "File handlers not confirmed. Run the check again.")
                exit(1)
            }
        }
        dispatchMain()
    }

    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        if args == ["--help"] { print(help); return }
        guard let lease = try? lockInstalledApp() else {
            print("Open the installed copy of Halcyon Files after the update completes.")
            exit(75)
        }
        defer { close(lease) }
        if args == ["handlers"] || args == ["handlers", "--apply"] { handlers(apply: args.count == 2) }
        guard let snapshot = ProfileSnapshot.installed else {
            print("Halcyon Files needs an installed desktop profile.")
            exit(78)
        }
        if args == ["profile-check"] { print(snapshot.revision); return }
        let profile = snapshot.profile
        let theme = ThemeSelection(profile: profile.id, base: profile.theme).current
        if args.first == "terminal" {
            do { try FilesHost.interactive(Array(args.dropFirst()), profile: profile, theme: theme) }
            catch { print("Could not start Yazi."); exit(69) }
        }
        if args.count == 2, args[0] == "host" {
            do { try FilesHost.run(args[1], profile: profile, theme: theme) }
            catch {
                // Caps+E is a fresh, unaddressed home window. A failed
                // enrollment cannot strand the keyboard launcher. A ticket
                // with a specific target must never silently change folders.
                if args[1] == "home", isatty(STDIN_FILENO) != 0, isatty(STDOUT_FILENO) != 0 {
                    Activity.start(.files)
                    Activity.record(.warning, .requestHeld, .unavailable)
                    Activity.finish()
                    try? FilesHost.openHome()
                }
                print("Could not start the Yazi session.")
                exit(69)
            }
        }

        let broker = FolderBroker(profile: profile)
        if args.isEmpty || (args.count == 1 && args[0].hasPrefix("-psn_")) {
            let app = NSApplication.shared
            let delegate = FolderDelegate(broker)
            app.setActivationPolicy(.accessory)
            app.delegate = delegate
            app.servicesProvider = delegate
            withExtendedLifetime(delegate) { app.run() }
            return
        }

        let json = args.last == "--json"
        let command = json ? Array(args.dropLast()) : args
        if command == ["status"] {
            let supported = (try? YaziClient.checkTools()) != nil
            let enabled = FileDefaults.handlesFolders(sample: FileDefaults.home)
            let reuse = FileDefaults.reuse(profile.id)
            let viewer = FileDefaults.viewer
            if json {
                let state: [String: Any] = ["schema": 1, "tools": supported, "folders": enabled,
                    "installed": FileDefaults.installed, "reuse": reuse, "theme": theme.rawValue,
                    "viewerPreference": viewer.rawValue]
                if let data = try? JSONSerialization.data(withJSONObject: state, options: .sortedKeys) {
                    print(String(decoding: data, as: UTF8.self))
                }
            } else {
                print("Halcyon Files · " + (supported ? "Yazi and ya \(YaziClient.version)" : "tools unavailable"))
                print("Folders · " + (enabled ? "Halcyon Files" : "another handler"))
                print("Reveal preference · " + (viewer == .halcyon ? "Halcyon Files" : viewer == .system ? "Finder" : "other"))
                print((reuse ? "Reuse on this workspace" : "New windows") + " · " + theme.name)
            }
            if !supported { exit(69) }
            return
        }
        if args == ["theme"] {
            do {
                let count = try FilesHost.refresh(theme, profile: profile.id)
                print("Yazi · \(theme.name) · \(count) registered sessions refreshed")
            } catch {
                Activity.start(.files)
                Activity.record(.warning, .actionFailed, .unconfirmed)
                print("Yazi theme refresh was not confirmed in every session.")
                exit(1)
            }
            return
        }
        if args == ["folder-default"] {
            guard FileDefaults.installed,
                  Bundle.main.bundleURL.standardizedFileURL == FileDefaults.bundle.standardizedFileURL,
                  (try? YaziClient.checkTools()) != nil else { exit(69) }
            Task { @MainActor in
                do {
                    try await FileDefaults.chooseFolders(useYazi: true)
                    guard FileDefaults.handlesFolders(sample: FileDefaults.home) else {
                        throw FileDefaults.Failure.unconfirmed
                    }
                    print("Folder default verified · Halcyon Files")
                    exit(0)
                } catch {
                    let osError = error as NSError
                    let code = (osError.userInfo[NSUnderlyingErrorKey] as? NSError)?.code ?? osError.code
                    print("Folder default not confirmed (\(code)). Check Settings → Files.")
                    exit(1)
                }
            }
            dispatchMain()
        }
        guard command.count == 2, ["browse", "reveal"].contains(command[0]), command[1].hasPrefix("/") else {
            print(help)
            exit(64)
        }
        let target = URL(fileURLWithPath: command[1], isDirectory: command[0] == "browse")
        DispatchQueue.global(qos: .userInitiated).async {
            let result = broker.open(target, reveal: command[0] == "reveal")
            if json, let data = try? JSONEncoder().encode(result) { print(String(decoding: data, as: UTF8.self)) }
            else { print(result.summary) }
            exit(result.ok ? 0 : result.outcome == .effectUnknown ? 2 : 1)
        }
        dispatchMain()
    }
}
