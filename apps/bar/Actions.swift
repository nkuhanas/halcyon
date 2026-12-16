import AppKit
import BarChild
import BarHardware
import BarMemory
import Foundation
import NativeBar
import Synchronization

// No action socket, command-line dispatch, binding, event tap or keyboard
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
        let frame = CGRect(x: rect.maxX - 326, y: rect.minY - 164, width: 314, height: 158)
        let card = RailPanel(frame: frame, detail: true)
        let content = NSView(frame: CGRect(origin: .zero, size: frame.size))
        content.wantsLayer = true
        content.layer?.backgroundColor = NSColor(srgbRed: 30/255, green: 30/255, blue: 46/255, alpha: 0.99).cgColor
        content.layer?.cornerRadius = 14
        content.layer?.borderWidth = 1
        content.layer?.borderColor = NSColor.white.withAlphaComponent(0.12).cgColor
        func label(_ string: String, y: CGFloat, color: NSColor, size: CGFloat, strong: Bool = false) {
            let view = NSTextField(labelWithString: string)
            view.font = .systemFont(ofSize: size, weight: strong ? .semibold : .regular)
            view.textColor = color
            view.frame = CGRect(x: 18, y: y, width: 278, height: 22)
            content.addSubview(view)
        }
        let text = NSColor(srgbRed: 205/255, green: 214/255, blue: 244/255, alpha: 1)
        let blue = NSColor(srgbRed: 137/255, green: 180/255, blue: 250/255, alpha: 1)
        label("Halcyon", y: 120, color: blue, size: 17, strong: true)
        let n = surfaces.count
        label("Native bar on \(n) display\(n == 1 ? "" : "s")", y: 94, color: text, size: 14, strong: true)
        let healthy = feed.values(BarChild.now).values.filter(\.available).count
        let bank = feed.bank(surface.display.id, BarChild.now)
        let workspace = bank.canNavigate ? (bank.occupancyFresh ? "Workspaces current" : "Counts unavailable")
            : "Workspace data stale"
        label("\(healthy)/10 readings   ·   \(workspace)", y: 73, color: text, size: 12)
        label(mode == .login ? "Starts at login  ·  Keep awake: " + feed.awake.state.rawValue : "Current login only",
              y: 55, color: text, size: 12)
        let stop = NSButton(title: mode == .login ? "Stop until next login" : "Stop bar", target: self, action: #selector(requestStop))
        stop.bezelStyle = .rounded
        stop.refusesFirstResponder = true
        stop.frame = CGRect(x: 12, y: 13, width: 170, height: 32)
        content.addSubview(stop)
        let dismiss = NSButton(title: "Close", target: self, action: #selector(closeDetails))
        dismiss.refusesFirstResponder = true
        dismiss.bezelStyle = .rounded
        dismiss.frame = CGRect(x: 215, y: 13, width: 85, height: 32)
        content.addSubview(dismiss)
        card.contentView = content
        card.ignoresMouseEvents = false
        card.orderFrontRegardless()
        details = card
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self, weak card] in
            if self?.details === card { self?.closeDetails() }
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
        let card = MemoryCard(size: frame.size, onSample: { [weak self] in self?.memorySamples &+= 1 }) { [weak self, weak popup] in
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
