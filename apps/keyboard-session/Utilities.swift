import AppKit
import BarChild
import DesktopProfile
import HalcyonActivity
import KeyboardLink
import KeyboardPolicy
import PointerPolicy

/// All subprocesses are fixed compatibility adapters. Dispatch never waits
/// for an app launch, Open panel or a confirmation inside the event tap.
@MainActor final class KeyboardUtilities {
    var failed: (() -> Void)?
    private var pending = Set<String>()
    private var generation: UInt64 = 0

    func cancel() { generation &+= 1 }

    func request(_ action: KeyAction, front: pid_t, stamp: UInt64, selection: Int?) {
        guard pending.count < 6, pending.insert(action.name).inserted else { failed?(); return }
        let current = generation
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            guard current == self.generation, KeyChannel.now - stamp < 200_000_000,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == front else {
                self.complete(action, success: false)
                return
            }
            switch action {
            case .capture(let mode):
                let location = FileManager.default.homeDirectoryForCurrentUser
                    .appendingPathComponent("Applications/Halcyon Capture.app")
                guard location.resolvingSymlinksInPath().path == location.path,
                      Bundle(url: location)?.bundleIdentifier == "io.halcyon.capture" else {
                    self.complete(action, success: false)
                    return
                }
                self.open(location, action, args: [mode.rawValue], background: true)
            case .utility(.launchOBS):
                self.open(URL(fileURLWithPath: "/Applications/OBS.app"), action, args: [], background: false)
            case .utility(let utility):
                if utility == .pasteFiles && selection != NSPasteboard.general.changeCount {
                    self.complete(action, success: false)
                    return
                }
                DispatchQueue.global(qos: .userInitiated).async {
                    let result = Self.apply(utility, front: front, stamp: stamp)
                    DispatchQueue.main.async { self.complete(action, success: result) }
                }
            case .stream, .desktop:
                self.complete(action, success: false)
            }
        }
    }

    private func open(_ url: URL, _ action: KeyAction, args: [String], background: Bool) {
        let options = NSWorkspace.OpenConfiguration()
        options.activates = !background
        options.createsNewApplicationInstance = background
        options.arguments = args
        options.promptsUserIfNeeded = false
        NSWorkspace.shared.openApplication(at: url, configuration: options) { [weak self] _, error in
            let ok = error == nil
            DispatchQueue.main.async { self?.complete(action, success: ok) }
        }
    }

    private func complete(_ action: KeyAction, success: Bool) {
        pending.remove(action.name)
        if !success { failed?() }
    }

    nonisolated private static func apply(_ utility: KeyAction.Utility, front: pid_t, stamp: UInt64) -> Bool {
        do {
            let store = PointerStore.installed
            let path: String
            let arguments: [String]
            switch utility {
            case .launchOBS: return false
            case .toggleCaps: return HIDKeyboards.toggleLock()
            case .toggleSleep:
                let script = try ProfileSnapshot.current().helper(.sleepMode)
                path = "/bin/bash"
                arguments = ["--noprofile", "--norc", script.path, "toggle"]
            case .confirmRestart:
                // This adapter requires a separate confirmation with Cancel
                // as the default. There is no direct restart operation.
                path = "/bin/bash"
                arguments = try ["--noprofile", "--norc", KeyHelper.restart.location(in: store)]
            case .pasteFiles:
                path = "/usr/bin/osascript"
                arguments = try [KeyHelper.picker.location(in: store), KeyHelper.row.location(in: store)]
            }
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == front,
                  KeyChannel.now - stamp < 300_000_000 else { return false }
            _ = try BarChild.capture(path, arguments, timeout: 120_000_000_000, limit: 4096)
            return true
        } catch { return false }
    }
}
