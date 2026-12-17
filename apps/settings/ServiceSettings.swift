import AppKit
import DesktopProfile
import HalcyonEvents
import SettingsUI
import SuiteLink
import SuiteModel

/// Previews are delivered only to the open Clipboard page. Invalidation
/// signals carry no content or authority. Only observations may retry.
@MainActor final class ServiceSettings {
    private let view: ServicePages
    private let machine: EventFeed<Bool, MachineReading>
    private let clipboard: EventFeed<Bool, ClipboardReading>
    private let revision: String
    private var section: SettingsUI.Section?
    private var generation: UInt64 = 0
    private var expiry: DispatchWorkItem?
    private var visible = true
    private var reconnecting = false

    init(_ view: ServicePages, revision: String) {
        self.view = view
        self.revision = revision
        machine = EventFeed(EventSignal(.machineStatus)) { _ in
            (true, try ServiceClient.machine(.status, revision: revision))
        }
        clipboard = EventFeed(EventSignal(.clipboardStatus)) { _ in
            (true, try ServiceClient.clipboard(.history, revision: revision))
        }
    }

    func start() {
        view.visit = { [weak self] in self?.show($0) }
        view.request = { [weak self] action in
            self?.perform { revision in
                _ = try ServiceClient.machine(action, revision: revision)
                return nil
            }
        }
        view.command = { [weak self] action in
            self?.perform { revision in
                _ = try ServiceClient.clipboard(action, revision: revision)
                if case .restore = action { return "Copied locally." }
                return nil
            }
        }
        view.privacy = {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy") {
                NSWorkspace.shared.open(url)
            }
        }
        view.reload = { [weak self] in
            guard let self else { return }
            if section == .clipboard { refresh() }
            else { view.request?(.refresh) }
        }
    }

    private func show(_ page: SettingsUI.Section) {
        stop()
        guard visible else { return }
        section = page
        switch page {
        case .power, .system:
            machine.start { [weak self] update in
                guard let self, !view.busy else { return }
                scheduleRefresh()
                view.now = PacketIO.now
                if let result = try? update.get() {
                    view.machine = result
                    recovered()
                } else {
                    reconnecting = true
                    view.machine = nil
                    view.message = "Bar unavailable. Check that Halcyon Bar is running."
                }
            }
        case .clipboard:
            clipboard.start { [weak self] update in
                guard let self, !view.busy else { return }
                scheduleRefresh()
                view.clipboard = try? update.get()
                if view.clipboard == nil {
                    reconnecting = true
                    view.message = "Halcyon Input is unavailable."
                } else { recovered() }
            }
        default: break
        }
    }

    func visibility(_ visible: Bool, page: SettingsUI.Section) {
        guard visible != self.visible else { return }
        self.visible = visible
        show(page)
    }

    func disconnected(clipboard: Bool) {
        guard let section, clipboard ? section == .clipboard : section == .system || section == .power else { return }
        show(section)
    }

    private func recovered() {
        if reconnecting { view.message = nil }
        reconnecting = false
    }

    // Events are hints. A crashed service must not leave stale previews
    // or controls visible indefinitely even if its final signal is lost.
    private func scheduleRefresh() {
        expiry?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.refresh() }
        expiry = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 15, execute: item)
    }

    private func perform(_ effect: @Sendable @escaping (String) throws -> String?) {
        guard !view.busy, section != nil else { return }
        let token = generation, revision = revision
        view.busy = true
        view.message = nil
        Task { [weak self] in
            let response = await Task.detached(priority: .userInitiated) {
                Result { try effect(revision) }
            }.value
            guard let self, generation == token else { return }
            view.busy = false
            switch response {
            case .success(let message): view.message = message
            case .failure: view.message = "Couldn’t confirm the request. Check the current state before retrying."
            }
            refresh()
        }
    }

    func refresh() {
        switch section {
        case .clipboard: clipboard.refresh()
        case .power, .system: machine.refresh()
        default: break
        }
    }

    func stop() {
        generation &+= 1
        expiry?.cancel()
        expiry = nil
        section = nil
        reconnecting = false
        machine.stop()
        clipboard.stop()
        view.machine = nil
        view.clipboard = nil
        view.message = nil
        view.busy = false
    }
}
