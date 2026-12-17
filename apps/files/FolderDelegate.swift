import AppKit
import FileDefaults
import FileSession
import HalcyonActivity

/// Short-lived Launch Services and macOS Services endpoint. There is no
/// login job, background enumeration, clipboard listener or global binding.
@MainActor
final class FolderDelegate: NSObject, NSApplicationDelegate {
    private let broker: FolderBroker
    private let lane = DispatchQueue(label: "io.halcyon.files", qos: .userInitiated)
    private var pending = 0
    private var expiry: DispatchWorkItem?
    private var received = false

    init(_ broker: FolderBroker) { self.broker = broker }

    func applicationWillFinishLaunching(_ notification: Notification) {
        Activity.start(.files)
        NSAppleEventManager.shared().setEventHandler(self, andSelector: #selector(receiveReveal(_:reply:)),
            forEventClass: AEEventClass(kAEMiscStandards), andEventID: AEEventID(kAEMakeObjectsVisible))
    }

    // Accepted only on this bundle's Apple event port. No outbound Apple
    // events or interception of requests explicitly addressed to Finder.
    @objc private func receiveReveal(_ request: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        received = true
        guard let direct = request.paramDescriptor(forKeyword: keyDirectObject),
              let urls = RevealEvent.urls(direct), enqueue(urls, reveal: true) else {
            reply.setParam(NSAppleEventDescriptor(int32: Int32(errAEEventNotHandled)), forKeyword: keyErrorNumber)
            Activity.record(.warning, .requestHeld, .refused)
            return
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Leave time for Services to deliver its first message.
        scheduleExit(after: 5)
    }

    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool { !received }

    func applicationOpenUntitledFile(_ sender: NSApplication) -> Bool {
        enqueue([FileDefaults.home])
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if pending == 0 { _ = enqueue([FileDefaults.home]) }
        return false
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        if !enqueue(urls) { Activity.record(.warning, .requestHeld, .capacity) }
    }

    @objc func revealInHalcyon(_ board: NSPasteboard, userData: String?,
                                error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        guard board.name != .general,
              let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
              urls.count == 1, enqueue(urls, reveal: true)
        else {
            error.pointee = "Choose one file to reveal in Yazi."
            return
        }
    }

    private func enqueue(_ urls: [URL], reveal: Bool? = nil) -> Bool {
        received = true
        guard (1...8).contains(urls.count), pending + urls.count <= 8, urls.allSatisfy(\.isFileURL) else { return false }
        expiry?.cancel()
        pending += urls.count
        for url in urls {
            lane.async { [broker] in
                let receipt = broker.open(url, reveal: reveal)
                DispatchQueue.main.async { [weak self] in self?.completed(receipt) }
            }
        }
        return true
    }

    private func completed(_ receipt: FileReceipt) {
        pending -= 1
        if !receipt.ok {
            Activity.record(.warning, .actionFailed, receipt.outcome == .effectUnknown ? .unconfirmed : .refused)
        }
        scheduleExit(after: 1)
    }

    private func scheduleExit(after seconds: Int) {
        guard pending == 0 else { return }
        expiry?.cancel()
        let task = DispatchWorkItem { [weak self] in
            guard self?.pending == 0 else { return }
            NSApplication.shared.terminate(nil)
        }
        expiry = task
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(seconds), execute: task)
    }
}
