import AppKit
import Carbon
import SuiteLink
import SuiteModel
import DesktopProfile
import HalcyonActivity
import KeyboardLink
import KeyboardPolicy
import PointerPolicy

/// Dispatch never waits
/// for an app launch, Open panel or a confirmation inside the event tap.
@MainActor final class KeyboardUtilities {
    var failed: (() -> Void)? { didSet { screen.failed = failed } }
    let screen = BuiltInDisplay()
    private var pending = Set<String>()
    private var generation: UInt64 = 0

    func cancel() { generation &+= 1 }

    func request(_ action: KeyAction, front: pid_t, stamp: UInt64) {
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
            case .utility(.toggleLaptopScreen):
                self.screen.toggle()
                self.complete(action, success: true)
            case .utility(let utility):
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
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == front,
              KeyChannel.now - stamp < 300_000_000 else { return false }
        switch utility {
        case .launchOBS, .pasteFiles, .toggleLaptopScreen: return false
        case .toggleCaps: return HIDKeyboards.toggleLock()
        case .toggleSleep:
            guard let snapshot = ProfileSnapshot.installed,
                  snapshot.profile.integrations.contains(.sleepMode) else { return false }
            return (try? ServiceClient.machine(.keyboardToggle, revision: snapshot.revision))?.power.change == .working
        case .confirmRestart: return RestartPrompt.confirm()
        }
    }
}
