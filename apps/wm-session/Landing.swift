import AppKit
import OwnerDesktop

// A passive, short-lived explanation for a lost key window. This can
// buy time to inspect the exact foreground process. It never grants
// focus, associates a new window, or changes its destination.
package struct LandingLaunch: Sendable {
    private let home: Int
    private let sequence, expires, process, birth: UInt64

    package init?(_ ticket: LaunchMatch) {
        guard ticket.origin.anchor == nil else { return nil }
        home = ticket.origin.home
        sequence = ticket.origin.sequence
        expires = ticket.origin.expires
        process = ticket.process
        birth = ticket.birth
    }

    package func matches(slot: Int, intent: UInt64, pid: UInt64, born: UInt64, at now: UInt64) -> Bool {
        home == slot && sequence == intent && now < expires &&
            pid != 0 && born != 0 && pid == process && born == birth
    }
}

// A new launch can activate before it publishes its first ordinary
// window. Bound the gap from loss of the key window, not from the time
// the owner originally entered this workspace.
package struct LandingState {
    package enum Action { case none, reconcile, awaitLaunch, expire, launchExpired }
    package private(set) var slot: Int?
    private var lost: UInt64?

    package init() {}

    package mutating func select(_ new: Int?) -> Bool {
        guard new != slot else { return false }
        slot = new
        lost = nil
        return true
    }

    package mutating func check(receiving: Bool, at now: UInt64, matchedLaunch: Bool = false) -> Action {
        guard slot != nil, !receiving else {
            lost = nil
            return .none
        }
        guard let lost else {
            self.lost = now
            return .reconcile
        }
        // A matching process has its own bounded launch probes. Do
        // not turn each lost-key heartbeat into an immediate census.
        if matchedLaunch {
            return now < lost + 1_200 * Clock.ms ? .awaitLaunch : .launchExpired
        }
        return now < lost + 450 * Clock.ms ? .reconcile : .expire
    }
}

// A deliberately empty workspace still needs a safe foreground receiver.
// This real app window does not inspect, save or forward typed characters.
@MainActor final class Landing {
    private var panel: NSWindow?
    private var state = LandingState()
    var presented: Bool { state.slot != nil }

    func check(at now: UInt64, fences: Fences) -> LandingState.Action {
        let receiving = NSApp.isActive && panel?.isKeyWindow == true
        var matched = false
        if !receiving, let slot = state.slot,
           let launch = fences.landingLaunch.withLock({ $0 }),
           let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
           let life = try? Lifetime(pid) {
            matched = launch.matches(slot: slot, intent: fences.intent.load(ordering: .acquiring),
                                     pid: UInt64(pid), born: life.birth, at: now)
        }
        return state.check(receiving: receiving, at: now, matchedLaunch: matched)
    }

    private let send: (Command) -> Void
    init(_ send: @escaping (Command) -> Void) { self.send = send }

    func show(_ number: Int, on screens: DisplayCut) {
        guard state.select(number) || panel?.isVisible != true else { return }
        closePanel()
        let screen = screens.screens[screens.destination(number) - 1].work
        let rect = NSRect(x: screen.x + (screen.width - 368) / 2,
                          y: screens.screens[0].bounds.height - screen.y - (screen.height + 144) / 2,
                          width: 368, height: 144)
        let window = NSWindow(contentRect: rect, styleMask: [.titled, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.animationBehavior = .none
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.title = "Workspace \(number)"
        window.appearance = NSAppearance(named: .darkAqua)
        let text = NSTextField(labelWithString: "Workspace \(number)")
        text.font = .systemFont(ofSize: 22, weight: .semibold)
        text.alignment = .center
        text.frame = CGRect(x: 10, y: 83, width: 348, height: 32)
        window.contentView?.addSubview(text)
        for i in 0...1 {
            let button = NSButton(title: i == 0 ? "Open Ghostty" : "Browse with Yazi",
                                  target: self, action: #selector(open(_:)))
            button.tag = i
            button.bezelStyle = .push
            button.frame = CGRect(x: 20 + 166 * i, y: 26, width: 162, height: 40)
            window.contentView?.addSubview(button)
        }
        panel = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    @objc private func open(_ button: NSButton) { send(.launch(button.tag == 0 ? .ghostty : .yazi)) }

    func hide() {
        _ = state.select(nil)
        closePanel()
    }

    private func closePanel() {
        panel?.orderOut(nil)
        panel?.close()
        panel = nil
    }
}
