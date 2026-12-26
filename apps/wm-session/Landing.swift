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

// Preserve a local key receiver without drawing anything or intercepting
// pointer events. A borderless window needs explicit key eligibility.
@MainActor private final class EmptyReceiver: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func keyDown(with event: NSEvent) {}
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

extension LandingState {
    // The last page can lag a partially completed switch. A hidden
    // assignment alone cannot take focus from a still visible surface.
    package static func parkedFocus(_ observed: Rect?, on screens: [Screen]) -> Bool {
        guard let observed else { return false }
        return Screen.parked(observed, on: screens)
    }

    // Keep the entire footprint behind the selected display's rail.
    package static func receiverFrame(_ screen: Rect, primaryHeight: Int) -> CGRect {
        CGRect(x: screen.x + 2, y: primaryHeight - screen.y - 3, width: 1, height: 1)
    }
}

@MainActor final class Landing {
    private var receiver: EmptyReceiver?
    private var state = LandingState()
    private var claim: Task<Void, Never>?
    var presented: Bool { state.slot != nil }

    func check(at now: UInt64, fences: Fences) -> LandingState.Action {
        let receiving = NSApp.isActive && receiver?.isKeyWindow == true
        var matched = false
        if !receiving, let slot = state.slot,
           let launch = fences.landingLaunch.withLock({ $0 }),
           let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
           let life = try? Lifetime(pid) {
            matched = launch.matches(slot: slot, intent: fences.inbox.intent,
                                     pid: UInt64(pid), born: life.birth, at: now)
        }
        return state.check(receiving: receiving, at: now, matchedLaunch: matched)
    }

    func show(_ number: Int, on screen: Screen, primaryHeight: Int,
              report: @escaping @MainActor (ReceiverTrace.Way) -> Void) {
        let moved = state.select(number)
        guard moved || receiver?.isKeyWindow != true else { return }
        let rect = LandingState.receiverFrame(screen.bounds, primaryHeight: primaryHeight)
        let window: EmptyReceiver
        if let receiver {
            window = receiver
            window.setFrame(rect, display: false)
        } else {
            window = EmptyReceiver(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.isRestorable = false
            window.animationBehavior = .none
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false
            window.ignoresMouseEvents = true
            window.isExcludedFromWindowsMenu = true
            window.collectionBehavior = [.stationary, .ignoresCycle, .fullScreenNone]
            window.setAccessibilityElement(false)
            receiver = window
        }
        window.makeKeyAndOrderFront(nil)
        if moved || claim == nil { take(window, for: number, report) }
    }

    // macOS can ignore a background app that asks to come forward, and says
    // nothing. Check, then ask through Accessibility, as for any other app.
    private func take(_ window: NSWindow, for slot: Int, _ report: @escaping @MainActor (ReceiverTrace.Way) -> Void) {
        claim?.cancel()
        guard !NSApp.isActive else { claim = nil; return }
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        claim = Task { [weak self] in
            var result = ReceiverTrace.Way.refused
            for way in [ReceiverTrace.Way.request, .accessibility] {
                if way == .request { NSRunningApplication.current.activate(options: []) } else { NativeWindow.bringSelfForward() }
                try? await Task.sleep(for: .milliseconds(80))
                guard !Task.isCancelled, let self, self.state.slot == slot else { return }
                if NSApp.isActive {
                    window.makeKeyAndOrderFront(nil)
                    result = way
                    break
                }
                // Another app came forward meanwhile. Leave the keyboard with it.
                guard NSWorkspace.shared.frontmostApplication?.processIdentifier == front else { break }
            }
            self?.claim = nil
            report(result)
        }
    }

    func hide() {
        guard state.select(nil) else { return }
        claim?.cancel()
        claim = nil
        receiver?.orderOut(nil)
    }
}
