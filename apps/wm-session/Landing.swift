import AppKit
import OwnerDesktop

// A deliberately empty workspace still needs a safe foreground receiver.
// This real app window does not inspect, save or forward typed characters.
@MainActor final class Landing {
    private var panel: NSWindow?
    private let send: (Command) -> Void
    init(_ send: @escaping (Command) -> Void) { self.send = send }

    func show(_ number: Int, on screens: DisplayCut) {
        if panel?.isVisible == true && NSApp.isActive { return }
        hide()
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

    var unsafe: Bool { panel?.isVisible == true && !NSApp.isActive }

    func hide() {
        panel?.orderOut(nil)
        panel?.close()
        panel = nil
    }
}
