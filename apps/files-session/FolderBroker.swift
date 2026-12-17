import AppKit
import AppWorkflows
import DesktopProfile
import FileDefaults
import Foundation

package struct FileReceipt: Encodable, Sendable {
    package enum Outcome: String, Encodable, Sendable { case verified, refused, effectUnknown }
    package enum Route: String, Encodable, Sendable { case none, window, tab, existing }
    package let outcome: Outcome
    package let route: Route
    package let action: String
    package let issue: String?
    package let durationUS: UInt64
    package let presented: Bool

    package var ok: Bool { outcome == .verified }
    package var summary: String {
        if let issue {
            let detail = FileIssue(rawValue: issue)?.message ?? "Yazi could not confirm this request."
            return (outcome == .effectUnknown ? "Unconfirmed · " : "Withheld · ") + detail
        }
        let opened = action == "reveal" ? "Revealed in Yazi" : "Opened in Yazi"
        return opened + (presented ? "" : " · left in the background")
    }
}

package enum FileRouting {
    /// A single confirmed session may be reused. Never pick the first of
    /// several windows by PID, MRU, title, hover or pointer coordinates.
    package static func decide(reuse: Bool, eligible: Int, cut: YaziCut?, parent: String) -> FileReceipt.Route {
        guard reuse, eligible == 1, let cut, cut.idle, cut.active.loaded else { return .window }
        if cut.active.cwd.utf8.elementsEqual(parent.utf8) { return .existing }
        return cut.tabs.count < 9 ? .tab : .window
    }
}

/// The per-request lock is inter-process, including CLI and Launch Services.
/// Only this background lane can dispatch. Once a command may have been
/// observed, an error cannot silently create another window or issue a retry.
package struct FolderBroker: Sendable {
    private let profile: DesktopProfile
    package init(profile: DesktopProfile) { self.profile = profile }

    package func open(_ url: URL, reveal: Bool? = nil) -> FileReceipt {
        let start = PrivateStore.now
        var operation = Attempt(profile: profile, start: start, action: reveal == true ? "reveal" : "browse")
        do {
            let target = try FileTarget(url, reveal: reveal)
            operation.action = target.name == nil ? "browse" : "reveal"
            return try operation.perform(target)
        } catch let error as FileIssue {
            return operation.failure(error.rawValue)
        } catch {
            return operation.failure(FileIssue.offline.rawValue)
        }
    }
}

private struct Attempt {
    let profile: DesktopProfile
    let start: UInt64
    var action: String
    var route: FileReceipt.Route = .none
    var sent = false
    var deadline: UInt64 { start + 4_500_000_000 }

    func receipt(_ outcome: FileReceipt.Outcome, _ issue: String? = nil, presented: Bool = false) -> FileReceipt {
        FileReceipt(outcome: outcome, route: route, action: action, issue: issue,
                    durationUS: (PrivateStore.now - start) / 1_000, presented: presented)
    }

    func failure(_ reason: String) -> FileReceipt {
        receipt(sent ? .effectUnknown : .refused, reason)
    }

    mutating func perform(_ target: FileTarget) throws -> FileReceipt {
        let registry = try Receivers(profile: profile.id)
        let lease = try PrivateStore.lock(registry.directory, name: "request", wait: 250_000_000)
        defer { close(lease) }
        let origin = try DesktopEvidence.front()
        let scope = try? OwnerScope(registry)
        try YaziClient.checkTools()
        let reuse = FileDefaults.reuse(profile.id)
        var matches: [(YaziClient, UInt32)] = []
        if reuse, let scope {
            for entry in try registry.current() where !entry.paletteOnly {
                guard let terminal = entry.terminal, let alias = scope.match(terminal) else { continue }
                matches.append((YaziClient(entry), alias))
                if matches.count > 1 { break }
            }
        }
        let before = matches.count == 1 ? try? matches[0].0.read(name: target.name, until: deadline) : nil
        route = FileRouting.decide(reuse: reuse, eligible: matches.count, cut: before, parent: target.parent)
        let peer: YaziClient
        let ready: YaziCut
        let alias: UInt32?
        let end = deadline
        let newlyOpened = route == .window
        if newlyOpened {
            let launch = NewWindow(registry: registry, profile: profile, target: target, deadline: end)
            peer = try launch.launch(check: {
                try scope?.confirm(registry)
                guard try DesktopEvidence.front() == origin else { throw FileIssue.interrupted }
            }, sent: { sent = true })
            ready = try loaded(peer, target: target, prior: nil)
            alias = try waitForHome(peer, scope: scope, registry: registry)
        } else {
            guard let scope, let before, let (existing, matched) = matches.first,
                  let terminal = existing.receiver.terminal else { throw FileIssue.wrongWorkspace }
            alias = matched
            peer = existing
            try scope.confirm(registry, terminal: terminal, alias: matched)
            guard try DesktopEvidence.front() == origin else { throw FileIssue.interrupted }
            if route == .tab {
                guard try peer.read(name: target.name, until: end) == before else { throw FileIssue.wrongTab }
                try scope.confirm(registry, terminal: terminal, alias: matched)
                guard try DesktopEvidence.front() == origin else { throw FileIssue.interrupted }
                sent = true
                try peer.createTab(target, until: end)
                ready = try loaded(peer, target: target, prior: before)
            } else {
                ready = before
            }
        }
        guard let terminal = peer.receiver.terminal else { throw FileIssue.terminal }
        let check: RevealPeer.Fence = {
            try scope?.confirm(registry, terminal: terminal, alias: alias)
            let owner = try DesktopEvidence.front()
            guard owner == origin || (newlyOpened && owner == terminal) else { throw FileIssue.interrupted }
            return try DesktopEvidence.witness(requireWindow: false)
        }
        try target.check()
        if target.name != nil {
            var adapter = try RevealPeer(clients: [peer], cuts: [ready], target: target, deadline: end,
                                         witness: check(), fence: check)
            let result = adapter.run()
            sent = sent || adapter.writes != 0
            switch result {
            case .verified: break
            case .refused(let reason), .effectUnknown(let reason): return failure(reason.rawValue)
            }
        } else {
            guard try peer.read(until: end) == ready else { throw FileIssue.wrongTab }
            try target.check()
            try scope?.confirm(registry, terminal: terminal, alias: alias)
        }
        guard PrivateStore.now < end else { throw FileIssue.timeout }
        // Opening a window and granting foreground attention are distinct.
        // Never pull a request back to a workspace the owner has since left.
        let shown = present(terminal, origin: origin, registry: registry, scope: scope, alias: alias)
        return receipt(.verified, presented: shown)
    }

    private func loaded(_ peer: YaziClient, target: FileTarget, prior: YaziCut?) throws -> YaziCut {
        var delay: UInt32 = 10_000
        while PrivateStore.now < deadline {
            try target.check()
            do {
                let cut = try peer.read(name: target.name, until: deadline)
                if let prior {
                    if cut.tabs.count == prior.tabs.count && cut != prior { throw FileIssue.wrongTab }
                    if cut.tabs.count == prior.tabs.count + 1 && cut.active.loaded {
                        guard cut.addsOneTab(to: prior, parent: target.parent) else { throw FileIssue.wrongTab }
                        return cut
                    }
                    if cut.tabs.count != prior.tabs.count && cut.tabs.count != prior.tabs.count + 1 {
                        throw FileIssue.wrongTab
                    }
                } else if cut.active.loaded {
                    guard cut.tabs.count == 1, cut.idle,
                          cut.active.cwd.utf8.elementsEqual(target.parent.utf8) else { throw FileIssue.wrongTab }
                    return cut
                }
            } catch FileIssue.offline where prior == nil {
                // A registered process may still be starting its DDS client.
            } catch FileIssue.timeout where prior == nil {
                // A timeout is safe to retry only for this read-only probe.
            }
            usleep(delay)
            delay = min(delay * 2, 100_000)
        }
        throw FileIssue.loading
    }

    private func waitForHome(_ peer: YaziClient, scope: OwnerScope?, registry: Receivers) throws -> UInt32? {
        guard let scope, let terminal = peer.receiver.terminal else { return nil }
        let end = min(deadline, PrivateStore.now + 1_200_000_000)
        repeat {
            try scope.confirm(registry)
            if let alias = try OwnerScope(registry).match(terminal) { return alias }
            usleep(30_000)
        } while PrivateStore.now < end
        throw FileIssue.wrongWorkspace
    }

    private func present(_ terminal: ProcessLife, origin: ProcessLife, registry: Receivers,
                         scope: OwnerScope?, alias: UInt32?) -> Bool {
        guard let front = try? DesktopEvidence.front() else { return false }
        if front == terminal { return true }
        guard route != .window, front == origin, let scope,
              (try? scope.confirm(registry, terminal: terminal, alias: alias)) != nil else { return false }
        return DesktopEvidence.main {
            guard let app = NSRunningApplication(processIdentifier: terminal.pid),
                  app.bundleIdentifier == "com.mitchellh.ghostty", ProcessLife(terminal.pid) == terminal,
                  (try? DesktopEvidence.front()) == origin else { return false }
            return app.activate(options: [])
        }
    }
}
