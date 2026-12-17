import AppKit
import HalcyonAppearance
import HalcyonEvents
import HalcyonNotifications
import HalcyonUI
import NativeBar

/// One host for all displays. The primary rail can present one passive notice.
/// Only explicit, same-panel owner gestures can open the interactive history.
@MainActor
final class BarActivity {
    let inbox = Inbox(journal: .local)
    private var scope: ViewScope?
    private var banner: SurfacePanel?
    private weak var owner: Panels?

    func start(_ owner: Panels) {
        guard scope == nil else { return }
        self.owner = owner
        let session = ViewScope()
        scope = session
        inbox.start { [weak self] in self?.canShow == true }
        session.onClose { [inbox] in inbox.stop() }
        let surfaces = EventSignal(.captureSurface).observe { [weak self] in
            if let self, self.banner != nil, !self.canShow { self.suppress() }
        }
        session.onClose { surfaces?.cancel() }
        session.bind({ [inbox] in inbox.banner }) { [weak self] _ in self?.redraw() }
    }

    func stop() {
        scope?.close()
        scope = nil
        owner = nil
        hide()
    }

    private var canShow: Bool {
        guard let owner, scope?.isActive == true, owner.details == nil else { return false }
        // Only check our own app and only when presenting. Never enumerate
        // external windows, request screen access or interrupt a capture.
        return NSRunningApplication.runningApplications(withBundleIdentifier: "io.halcyon.capture").isEmpty
    }

    private func hide() {
        banner?.orderOut(nil)
        banner?.close()
        banner = nil
    }

    func suppress() {
        inbox.suppress()
        hide()
    }

    func redraw() {
        guard let event = inbox.banner, canShow, let owner,
              let source = owner.surfaces.first(where: { $0.display.id == CGMainDisplayID() }),
              let frame = SurfacePlacement.belowRail(source.panel.frame, in: source.display.bounds, size: BannerView.size)
        else { hide(); return }
        if let content = banner?.contentView as? BannerView {
            content.apply(event, theme: owner.painter.theme)
            return
        }
        let panel = SurfacePanel(frame: frame, role: .notice)
        panel.contentView = BannerView(event, theme: owner.painter.theme)
        banner = panel
        panel.orderFrontRegardless()
    }
}

extension Panels {
    func toggleActivity(_ surface: Surface) {
        guard surfaces.contains(where: { $0 === surface }), !surface.panel.ignoresMouseEvents else { return }
        if let details {
            let same = details.contentView is ActivityCard && details.screen == surface.panel.screen
            closeDetails()
            if same { return }
        }
        let screen = surface.display.bounds
        let rail = surface.panel.frame
        let room = CGSize(width: screen.width - 16, height: rail.minY - screen.minY - 14)
        guard let size = ActivityCard.size(available: room),
              let frame = SurfacePlacement.belowRail(rail, in: screen, size: size) else { return }
        activity.suppress()
        let panel = SurfacePanel(frame: frame, role: .popover)
        panel.contentView = ActivityCard(size: size, theme: painter.theme, inbox: activity.inbox) { [weak self, weak panel] in
            guard let self, let panel, self.details === panel else { return }
            self.closeDetails()
        }
        details = panel
        surface.view.openPanel = .module(.clock)
        panel.ignoresMouseEvents = false
        panel.orderFrontRegardless()
    }
}
