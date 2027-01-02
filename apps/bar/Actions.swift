import AppKit
import FilesLink
import HalcyonAppearance
import HalcyonUI
import HalcyonNotifications
import BarChild
import BarHardware
import BarMemory
import Foundation
import NativeBar
import MachineServices
import SuiteModel
import Synchronization

// Local, matched down/up pairs or wheel events. Power shares the login owner with Settings and Input.
@MainActor
final class Actions {
    weak var owner: Panels?
    private let generation = Mutex<UInt64>(0)
    private var adjusting = false
    private var pending: (UInt32, Int)?
    private(set) var failures = 0

    func invalidate() {
        generation.withLock { $0 &+= 1 }
        pending = nil
    }

    func perform(_ target: Destination, kind: GestureKind) {
        switch (target, kind) {
        case (.openVPN, .primary) where Clients.hasVPN:
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: Clients.tailscale),
                                               configuration: .init()) { [weak self] _, error in
                if error != nil { DispatchQueue.main.async { self?.failures += 1 } }
            }
        case (.volume, .secondary):
            if let url = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension") {
                if !NSWorkspace.shared.open(url) { failures += 1 }
            }
        case let (.volume(device?), .primary): adjust(.toggle, device)
        case let (.volume(device?), .wheel(steps)): adjust(.steps(steps), device)
        case let (.sleep(disabled), .primary):
            guard Clients.hasSleep, owner?.feed.machine.accept(.setSleepDisabled(expected: disabled)) == true
            else { failures += 1; return }
        default: break
        }
    }

    private func adjust(_ edit: Audio.Edit, _ device: UInt32) {
        if adjusting {
            if case .steps(let amount) = edit {
                let steps = (pending?.0 == device ? pending?.1 ?? 0 : 0) + amount
                pending = (device, min(50, max(-50, steps)))
            } else { failures += 1 }
            return
        }
        adjusting = true
        let ticket = generation.withLock { $0 }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let confirmed = self.generation.withLock { $0 == ticket } && Audio.change(edit, on: device)
            DispatchQueue.main.async {
                self.adjusting = false
                if !confirmed { self.failures += 1 }
                self.owner?.feed.refresh(.audio)
                if let (device, steps) = self.pending, steps != 0 {
                    self.pending = nil
                    self.adjust(.steps(steps), device)
                } else { self.pending = nil }
            }
        }
    }

}

extension Panels {
    // The clock doubles as an in-place explanation and an independent exit
    // the owner can reach without knowing any command-line syntax.
    func toggleDetails(_ surface: Surface) {
        if let details {
            let same = details.contentView is BarDetails && details.screen == surface.panel.screen
            closeDetails()
            if same { return }
        }
        guard let frame = SurfacePlacement.belowRail(surface.panel.frame, in: surface.display.bounds,
                                                       size: BarDetails.size) else { return }
        activity.suppress()
        let card = SurfacePanel(frame: frame, role: .popover)
        details = card
        surface.view.openPanel = .module(.clock)
        showSettings(in: card, for: surface)
        card.ignoresMouseEvents = false
        card.orderFrontRegardless()
    }

    func updateSettings(_ content: BarDetails, bank: Bank, readings: Int) {
        let policy: String = switch feed.awake.state {
        case .held: feed.awake.displayHeld ? "Display kept awake" : "System kept awake"
        case .unmanaged: "Sleep unmanaged"
        case .normal: "Sleep allowed"
        case .checking: "Checking sleep"
        case .unconfirmed: "Sleep unconfirmed"
        }
        content.refresh(bank: bank, native: feed.nativeSource, displays: surfaces.count, readings: readings,
                        total: feed.modules.count, policy: mode == .login
                            ? (Clients.hasSleep ? policy : "Sleep unmanaged") : "Manual bar")
    }

    func refreshDetailsTheme() {
        guard let details else { return }
        if let card = details.contentView as? PowerCard {
            showPower(in: details, display: card.display)
        } else if let card = details.contentView as? ClipCard {
            showClip(in: details, display: card.display)
        } else if let card = details.contentView as? ActivityCard {
            card.apply(painter.theme)
        } else if let memory = details.contentView as? MemoryCard {
            memory.apply(PanelPalette(painter.theme))
        } else if let settings = details.contentView as? BarDetails,
                  let surface = surfaces.first(where: { $0.display.id == settings.displayID }) {
            showSettings(in: details, for: surface)
        }
    }

    private var settingsApp: URL? {
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Applications/Halcyon Settings.app")
        guard url.resolvingSymlinksInPath().path == url.path,
              Bundle(url: url)?.bundleIdentifier == "io.halcyon.settings" else { return nil }
        return url
    }

    func openSettings() {
        guard let url = settingsApp else { NSSound.beep(); return }
        openSuite(url, arguments: [], background: false)
    }

    /// Same app, arguments and background launch as Input's capture keys.
    func capture(_ mode: String) {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications/Halcyon Capture.app")
        guard url.resolvingSymlinksInPath().path == url.path,
              Bundle(url: url)?.bundleIdentifier == "io.halcyon.capture" else { NSSound.beep(); return }
        openSuite(url, arguments: [mode], background: true)
    }

    private func openSuite(_ url: URL, arguments: [String], background: Bool) {
        let options = NSWorkspace.OpenConfiguration()
        options.activates = !background
        options.createsNewApplicationInstance = background
        options.arguments = arguments
        options.promptsUserIfNeeded = false
        NSWorkspace.shared.openApplication(at: url, configuration: options) { _, error in
            if error != nil { DispatchQueue.main.async { NSSound.beep() } }
        }
    }

    private func showSettings(in card: SurfacePanel, for surface: Surface) {
        outlines.refresh()
        let content = BarDetails(
            theme: painter.theme, login: mode == .login, displayID: surface.display.id,
            activity: { [weak self, weak card, weak surface] in
                guard let self, let card, self.details === card, let surface else { return }
                self.toggleActivity(surface)
            },
            outline: outlines.current, setOutline: { [weak self, weak card] next in
                guard let self, let card, self.details === card, card.contentView is BarDetails else { return }
                if !self.outlines.choose(next) { NSSound.beep() }
            },
            openSettings: settingsApp == nil ? nil : { [weak self, weak card] in
                guard let self, let card, self.details === card, card.contentView is BarDetails else { return }
                self.closeDetails()
                self.openSettings()
            },
            choose: { [weak self, weak card] next in
                guard let self, let card, self.details === card, self.painter.theme != next else { return }
                if self.themes.choose(next) { FilesLink.refreshTheme() } else { NSSound.beep() }
            },
            stop: { [weak self, weak card] in
                if let card, self?.details === card { self?.requestStop() }
            },
            close: { [weak self, weak card] in
                if let card, self?.details === card { self?.closeDetails() }
            })
        let now = BarChild.now
        updateSettings(content, bank: feed.bank(surface.display.id, now),
                       readings: feed.values(now).values.filter(\.available).count)
        card.contentView = content
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self, weak card, weak content] in
            if let card, self?.details === card, card.contentView === content { self?.closeDetails() }
        }
    }

    func toggleMemory(_ surface: Surface) {
        if let details {
            let same = details.contentView is MemoryCard && details.screen == surface.panel.screen
            closeDetails()
            if same { return }
        }
        guard let anchor = surface.view.scene?.pills.first(where: { $0.target == .memory })?.frame.midX else { return }
        let frame = MemoryCard.frame(rail: surface.panel.frame, screen: surface.display.bounds, anchor: anchor)
        activity.suppress()
        let popup = SurfacePanel(frame: frame, role: .popover)
        let card = MemoryCard(size: frame.size, palette: PanelPalette(painter.theme), onSample: { [weak self] in
            self?.memorySamples &+= 1
        }) { [weak self, weak popup] in
            if self?.details === popup { self?.closeDetails() }
        }
        popup.contentView = card
        popup.ignoresMouseEvents = false
        details = popup
        surface.view.openPanel = .module(.memory)
        popup.orderFrontRegardless()
        card.start()
    }

    @objc func closeDetails() {
        guard let popup = details else { return }
        details = nil
        for surface in surfaces { surface.view.openPanel = nil }
        popup.ignoresMouseEvents = true
        (popup.contentView as? MemoryCard)?.stop()
        (popup.contentView as? ActivityCard)?.stop()
        popup.orderOut(nil)
        popup.close()
    }
}

extension Panels {
    func togglePower(_ surface: Surface) {
        let same = (details?.contentView as? PowerCard)?.display == surface.display.id
        closeDetails()
        guard !same, let frame = SurfacePlacement.belowRail(surface.panel.frame, in: surface.display.bounds,
                                                            size: PowerCard.size) else { return }
        activity.suppress()
        let card = SurfacePanel(frame: frame, role: .popover)
        details = card
        surface.view.openPanel = .module(.sleep)
        showPower(in: card, display: surface.display.id)
        card.ignoresMouseEvents = false
        card.orderFrontRegardless()
    }

    func toggleClip(_ surface: Surface) {
        let same = (details?.contentView as? ClipCard)?.display == surface.display.id
        closeDetails()
        guard !same, let frame = SurfacePlacement.belowRail(surface.panel.frame, in: surface.display.bounds,
                                                            size: ClipCard.size) else { return }
        activity.suppress()
        let card = SurfacePanel(frame: frame, role: .popover)
        details = card
        surface.view.openPanel = .module(.clip)
        showClip(in: card, display: surface.display.id)
        feed.refresh(.clip)
        card.ignoresMouseEvents = false
        card.orderFrontRegardless()
    }

    func refreshClip() {
        (details?.contentView as? ClipCard)?.refresh(feed.clip, length: clipLength.current.seconds,
                                                          mic: clipMic.current == .on, level: clipMicLevel.current.percent)
    }

    // Capture owns the recorder and its permission. These are its own shortcuts.
    private func showClip(in panel: SurfacePanel, display: UInt32) {
        clipLength.refresh()
        clipMic.refresh()
        clipMicLevel.refresh()
        panel.contentView = ClipCard(theme: painter.theme, display: display, request: { [weak self] action in
            guard let self else { return }
            switch action {
            case .save: closeDetails(); capture("clip")
            case .toggle: capture("clipToggle")
            case .mic:
                _ = clipMic.choose(clipMic.current == .on ? .off : .on)
                refreshClip()
            case let .level(percent):
                if let next = ClipMicLevel(rawValue: String(percent)) { _ = clipMicLevel.choose(next) }
                refreshClip()
            case .settings: openSettings()
            }
        }, close: { [weak self, weak panel] in
            if self?.details === panel { self?.closeDetails() }
        })
        refreshClip()
    }

    func refreshPower() {
        (details?.contentView as? PowerCard)?.refresh(feed.awake, at: BarChild.now)
    }

    private func showPower(in panel: SurfacePanel, display: UInt32) {
        let generation = epoch
        let content = PowerCard(theme: painter.theme, display: display, request: { [weak self, weak panel] request in
            guard let self, let panel, self.details === panel, self.epoch == generation,
                  panel.contentView is PowerCard else { return }
            if !self.feed.machine.accept(request) { NSSound.beep() }
        }, close: { [weak self, weak panel] in
            if self?.details === panel { self?.closeDetails() }
        })
        panel.contentView = content
        refreshPower()
    }
}
