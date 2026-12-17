import AppKit
import HalcyonActivity
import HalcyonAppearance
import HalcyonEvents
import HalcyonNotifications
import HalcyonUI

extension Checks {
    private static func click(_ title: String, in view: NSView) throws {
        guard let button = view.subviews.compactMap({ $0 as? PanelButton }).first(where: { $0.title == title }),
              button.isEnabled, let action = button.action, button.sendAction(action, to: button.target)
        else { throw Failure("unavailable button \(title)") }
    }

    static func image(_ view: NSView) throws -> Data {
        try expect(view.window == nil, "fixture attached to window")
        view.layoutSubtreeIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw Failure("bitmap") }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let bytes = bitmap.representation(using: .png, properties: [:]) else { throw Failure("encoding") }
        return bytes
    }

    static func pictures(_ temp: URL, save: URL?) throws {
        // Yesterday, at fixed UTC times. Fits real retention without depending
        // on a particular calendar date, locale, profile or personal activity.
        let time = (ActivityItem.now / 86_400_000 - 1) * 86_400_000 + 54_640_000
        let events = [
            entry(.bar, .info, .ready, time: time - 65_000),
            entry(.wm, .info, .ready, time: time - 64_000),
            entry(.capture, .info, .recordingStarted, time: time - 53_000),
            entry(.capture, .info, .videoSaved, time: time - 32_000),
            entry(.bar, .warning, .workspaceFeed, .stale, time: time - 25_000),
            entry(.bar, .info, .workspaceFeed, .repaired, time: time - 23_000),
            entry(.wm, .warning, .placementHeld, .unconfirmed, time: time - 18_000),
            entry(.wm, .info, .holdCleared, time: time - 13_000),
            entry(.capture, .info, .imageSaved, time: time - 5_000)
        ]
        let store = Journal(root: temp.appendingPathComponent("views"))
        try store.append(events)
        let topic = EventSignal(.activity, isolated: UUID())
        let inbox = Inbox(journal: store, signal: topic)
        inbox.start { true }
        defer { inbox.stop() }
        try pump { inbox.timeline.rows.count == events.count }
        guard let size = ActivityCard.size(available: CGSize(width: 1024, height: 900)), let zone = TimeZone(secondsFromGMT: 0)
        else { throw Failure("canvas") }
        var dismissed = 0
        let card = ActivityCard(size: size, theme: .storm, inbox: inbox, zone: zone,
                                clock: { Date(timeIntervalSince1970: Double(time) / 1_000) },
                                dismiss: { dismissed += 1 })
        let banner = BannerView(inbox.timeline.rows[4], theme: .storm)
        func rows() -> [StatusRow] { card.subviews.compactMap { $0 as? StatusRow }.filter { !$0.isHidden } }
        func saveView(_ name: String, _ view: NSView) throws -> Data {
            let data = try image(view)
            if let save { try data.write(to: save.appendingPathComponent(name + ".png"), options: .withoutOverwriting) }
            return data
        }
        try expect(rows().count == 6 && rows().first?.accessibilityLabel()?.contains("Screenshot saved") == true,
                   "accessible status and order")
        let recent = try saveView("activity", card)
        let stale = try saveView("banner", banner)
        card.apply(.ivory)
        banner.apply(inbox.timeline.rows[4], theme: .ivory)
        try expect(try saveView("activity-ivory", card) != recent && rows().count == 6, "Ivory retains activity")
        try expect(try saveView("banner-ivory", banner) != stale, "Ivory warning")
        card.apply(.storm)
        banner.apply(inbox.timeline.rows[4], theme: .storm)
        try expect(try image(card) == recent && image(banner) == stale, "Ivory round trip")
        try click("›", in: card)
        try expect(rows().count == 3, "older page")
        try click("‹", in: card)
        try expect(try image(card) == recent, "paging round trip")
        try click("Issues", in: card)
        try expect(rows().count == 2 && rows().allSatisfy { $0.accessibilityLabel() != nil }, "issues filter")
        let issues = try saveView("issues", card)
        card.apply(.mocha)
        banner.apply(inbox.timeline.rows[4], theme: .mocha)
        try expect(try saveView("issues-mocha", card) != issues && rows().count == 2, "theme change preserves filter")
        try expect(try saveView("banner-mocha", banner) != stale, "banner palette")
        card.apply(.storm)
        try expect(try image(card) == issues, "palette round trip")
        try click("Recent", in: card)
        try click("Mute alerts", in: card)
        try pump { card.subviews.contains { ($0 as? PanelButton)?.title == "Resume alerts" } }
        try expect(inbox.muted, "mute gesture")
        try click("Resume alerts", in: card)
        try pump { card.subviews.contains { ($0 as? PanelButton)?.title == "Mute alerts" } }
        try click("✕", in: card)
        card.stop()
        try click("✕", in: card)
        try expect(dismissed == 1 && !inbox.muted, "stale release inert")
        let short = CGSize(width: 376, height: 224)
        try expect(ActivityCard.size(available: short) == short && ActivityCard.size(available: .zero) == nil, "fit")
        let compact = ActivityCard(size: short, theme: .mocha, inbox: inbox, zone: zone,
                                   clock: { Date(timeIntervalSince1970: Double(time) / 1_000) }, dismiss: {})
        _ = try saveView("compact-mocha", compact)
        try click("›", in: compact)
        let top = try image(compact)
        try store.append([entry(.capture, .info, .videoSaved, time: time)])
        topic.publish()
        try pump { inbox.timeline.rows.count == events.count + 1 }
        try pump { compact.accessibilityLabel()?.contains("10 events") == true }
        let first = compact.subviews.compactMap { $0 as? StatusRow }.first?.accessibilityLabel()
        try expect(try image(compact) != top && first?.contains("Placement on hold") == true,
                   "preserve older anchor when a new entry arrives")
        compact.stop()
        print("PASS · detached AppKit activity, banners, filters, paging, controls, accessibility, compact fit and theme round trip")
    }
}
