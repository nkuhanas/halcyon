import AppKit
import BarChild
import BarHardware
import BarMemory
import Foundation
import NativeBar
import Synchronization

// No inbound action socket, command-line dispatch, binding, event tap or keyboard
// monitor. Only the view's matching down/up pair or local wheel may enter.
@MainActor
final class Actions {
    weak var owner: Panels?
    private let generation = Mutex<UInt64>(0)
    private var adjusting = false
    private var pending: (UInt32, Int)?
    private var navigating = false
    private var changingSleep = false
    private(set) var failures = 0

    func invalidate() {
        generation.withLock { $0 &+= 1 }
        pending = nil
    }

    func perform(_ target: Destination, kind: GestureKind) {
        switch (target, kind) {
        case (.openVPN, .primary):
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
        case let (.workspace(number), .primary):
            guard !navigating else { failures += 1; return }
            navigating = true
            ownerRequest(.navigate(number))
        case let (.sleep(disabled), .primary):
            guard !changingSleep else { return }
            changingSleep = true
            ownerRequest(.toggleSleep(disabled: disabled))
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

    private func ownerRequest(_ request: Clients.Request) {
        let ticket = generation.withLock { $0 }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let accepted = self.generation.withLock { $0 == ticket } && Clients.send(request)
            DispatchQueue.main.async {
                if !accepted { self.failures += 1 }
                switch request {
                case .toggleSleep:
                    self.changingSleep = false
                    self.owner?.feed.refresh(.sleep)
                case .navigate:
                    self.navigating = false
                    self.owner?.feed.refresh(.reports)
                }
            }
        }
    }
}

extension Panels {
    // The clock doubles as an in-place explanation and an independent exit
    // the owner can reach without knowing any command-line syntax.
    func toggleDetails(_ surface: Surface) {
        if let details {
            let same = !(details.contentView is MemoryCard)
            closeDetails()
            if same { return }
        }
        let rect = surface.panel.frame
        let size = BarDetails.size
        let frame = CGRect(x: rect.maxX - size.width - 12, y: rect.minY - size.height - 7,
                           width: size.width, height: size.height)
        let card = RailPanel(frame: frame, detail: true)
        details = card
        showSettings(in: card, for: surface)
        card.ignoresMouseEvents = false
        card.orderFrontRegardless()
    }

    private func showSettings(in card: RailPanel, for surface: Surface) {
        let count = surfaces.count
        let readings = feed.values(BarChild.now).values.filter(\.available).count
        let bank = feed.bank(surface.display.id, BarChild.now)
        let workspace = bank.canNavigate ? (bank.occupancyFresh ? "Workspace counts current" : "Counts unavailable")
            : "Workspace data stale"
        let policy: String = switch feed.awake.state {
        case .held: "Display kept awake"
        case .normal: "Sleep allowed"
        case .checking: "Checking sleep"
        case .unconfirmed: "Sleep unconfirmed"
        }
        let content = BarDetails(
            theme: painter.theme, summary: "\(count) display\(count == 1 ? "" : "s")  ·  \(readings)/10 readings",
            workspace: workspace, policy: mode == .login ? policy : "Manual bar",
            login: mode == .login,
            choose: { [weak self, weak card] next in
                guard let self, let card, self.details === card, self.painter.theme != next else { return }
                self.applyTheme(next)
                self.showSettings(in: card, for: surface)
            },
            stop: { [weak self, weak card] in
                if let card, self?.details === card { self?.requestStop() }
            },
            close: { [weak self, weak card] in
                if let card, self?.details === card { self?.closeDetails() }
            })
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
        let popup = RailPanel(frame: frame, detail: true)
        let card = MemoryCard(size: frame.size, palette: PanelPalette(painter.theme), onSample: { [weak self] in
            self?.memorySamples &+= 1
        }) { [weak self, weak popup] in
            if self?.details === popup { self?.closeDetails() }
        }
        popup.contentView = card
        popup.ignoresMouseEvents = false
        details = popup
        popup.orderFrontRegardless()
        card.start()
    }

    @objc func closeDetails() {
        guard let popup = details else { return }
        details = nil
        popup.ignoresMouseEvents = true
        (popup.contentView as? MemoryCard)?.stop()
        popup.orderOut(nil)
        popup.close()
    }
}
