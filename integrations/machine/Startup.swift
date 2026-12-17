import AppKit
import BarChild
import BarHardware
import BarSession
import Darwin
import DesktopProfile
import Foundation
import HalcyonActivity
import SuiteLink
import SuiteModel
import Synchronization

final class ServiceGate: Sendable {
    private let open = Mutex(true)
    var valid: Bool { open.withLock { $0 } }
    func cancel() { open.withLock { $0 = false } }
}

package enum LoginClaim: Equatable, Sendable {
    case skipped, acquired, blocked

    /// The empty directory is shared with earlier login versions. Atomic
    /// creation also fences a second renderer after a crash in mid-launch.
    package static func claim(root: String, session: String, skip: String) -> Self {
        guard session != skip else { return .skipped }
        guard session.range(of: #"\A[A-Fa-f0-9-]{36}-[0-9]{1,10}\z"#, options: .regularExpression) != nil
        else { return .blocked }
        let location = root + "halcyon-login-" + session
        if mkdir(location, 0o700) == 0 { return .acquired }
        var s = stat()
        guard errno == EEXIST, lstat(location, &s) == 0, s.st_uid == getuid(), s.st_mode & S_IFMT == S_IFDIR,
              s.st_mode & 0o077 == 0 else { return .blocked }
        return .skipped
    }
}

package enum NetworkRefresh {
    package static func arguments(_ network: SystemPlan.Network) -> [String] {
        ["up", "--accept-routes=\(network.acceptRoutes)", "--exit-node=\(network.exitNode)",
         "--exit-node-allow-lan-access=\(network.allowLAN)"]
    }

    package static func result(_ report: TunnelSample) -> ServiceResult {
        guard let matches = report.matches else { return .unconfirmed }
        return matches && report.state == .exitOnline ? .confirmed : .unconfirmed
    }

    /// Readiness failures can be retried. An accepted or timed-out command
    /// must only be observed, never issued a second time.
    package static func run(_ network: SystemPlan.Network, attempts: Int,
                            current: () -> Bool, ready: () -> Bool, connect: ([String]) throws -> Void,
                            read: () -> TunnelSample, pause: () -> Void) -> (ServiceResult, TunnelSample?) {
        for index in 0..<attempts {
            if index != 0 { pause() }
            guard current() else { return (.changed, nil) }
            guard ready() else { continue }
            guard current() else { return (.changed, nil) }
            do { try connect(arguments(network)) }
            catch { return (.unconfirmed, nil) }
            var sample: TunnelSample?
            for i in 0..<3 {
                if i > 0 { pause() }
                guard current() else { break }
                let value = read()
                sample = value
                if result(value) == .confirmed { return (.confirmed, value) }
            }
            return (.unconfirmed, sample)
        }
        return (.unavailable, nil)
    }
}

@MainActor final class Startup: NSObject {
    var changed: (() -> Void)?
    var refresh: (() -> Void)?
    private var plan: SystemPlan?
    private var profileRevision = ""
    private var stored: UserDefaults?
    private var selectedID: String?
    private var running: [Int: UUID] = [:]
    private var closed = false
    private var loginPending = false
    private var networkFence: ServiceGate?
    private(set) var reading = SystemReading()

    private var preference: String { "login." + (plan?.profile ?? "") }

    func start(_ snapshot: ProfileSnapshot) {
        guard snapshot.profile.integrations.contains(.loginApps) else { return }
        profileRevision = snapshot.revision
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let installed = try? SystemPlan.Installation.current(snapshot.profile)
            let claim: LoginClaim
            if let installed, let root = try? RailEndpoint.directory(),
               let session = try? SystemPlan.Installation.login() {
                claim = .claim(root: root, session: session, skip: installed.skipLogin)
            } else { claim = .blocked }
            DispatchQueue.main.async { self?.load(installed?.plan, claim: claim) }
        }
    }

    private func load(_ config: SystemPlan?, claim: LoginClaim) {
        guard !closed else { return }
        guard let config else {
            reading.startup = .unavailable
            changed?()
            return
        }
        plan = config
        stored = UserDefaults(suiteName: "io.halcyon.system")
        reading.planID = UUID()
        reading.configured = true
        reading.loginEnabled = (stored?.object(forKey: preference) as? Bool) ?? true
        reading.canRestore = config.network != nil
        reading.apps = config.apps.map { LoginItem(label: $0.label, running: Self.live($0)) }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            center.addObserver(self, selector: #selector(process(_:)), name: name, object: nil)
        }
        if claim == .acquired && reading.loginEnabled {
            reading.startup = .working
            for index in config.apps.indices where !reading.apps[index].running { launch(index) }
            if let network = config.network { restore(network, automatic: true) }
            loginPending = true
            settle()
        } else if claim == .blocked {
            reading.startup = .refused
        }
        changed?()
    }

    private static func live(_ item: SystemPlan.App) -> Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: item.bundle)
            .contains { !$0.isTerminated }
    }

    @objc private func process(_ event: Notification) {
        guard !closed, let plan, let app = event.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              let index = plan.apps.firstIndex(where: { $0.bundle == app.bundleIdentifier }) else { return }
        reading.apps[index].running = Self.live(plan.apps[index])
        if reading.apps[index].running, running[index] != nil {
            finish(index)
        } else { changed?() }
    }

    func accept(_ action: MachineAction) -> Bool {
        guard !closed, let plan, let key = reading.planID else { return false }
        switch action {
        case .launch(key, let i) where plan.apps.indices.contains(i) && running[i] == nil:
            launch(i)
        case .setLogin(key, let enabled):
            guard let stored else { return false }
            stored.set(enabled, forKey: preference)
            reading.loginEnabled = stored.bool(forKey: preference)
        case .restoreNetwork(key):
            guard let network = plan.network, reading.restoring != .working else { return false }
            restore(network, automatic: false)
        default: return false
        }
        changed?()
        return true
    }

    private func launch(_ index: Int) {
        guard let item = plan?.apps[index] else { return }
        let id = UUID()
        running[index] = id
        reading.apps[index].result = .working
        guard !Self.live(item) else { finish(index); return }
        let revision = profileRevision
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let url = Self.resolve(item)
            let valid = (try? ProfileSnapshot.current().revision) == revision
            DispatchQueue.main.async {
                guard let self, !self.closed, self.running[index] == id else { return }
                guard valid, let url else { self.finish(index, missing: true); return }
                guard !Self.live(item) else { self.finish(index); return }
                let options = NSWorkspace.OpenConfiguration()
                options.activates = false
                options.hides = item.hidden
                options.createsNewApplicationInstance = false
                options.promptsUserIfNeeded = false
                NSWorkspace.shared.openApplication(at: url, configuration: options) { [weak self] _, _ in
                    DispatchQueue.main.async {
                        guard let self, self.running[index] == id else { return }
                        self.finish(index)
                    }
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            guard let self, running[index] == id else { return }
            finish(index)
        }
    }

    nonisolated private static func resolve(_ item: SystemPlan.App) -> URL? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: item.bundle),
              url.pathExtension == "app", url.resolvingSymlinksInPath().path == url.path,
              ["/Applications/", "/System/Applications/", NSHomeDirectory() + "/Applications/"]
                .contains(where: { url.path.hasPrefix($0) }),
              Bundle(url: url)?.bundleIdentifier == item.bundle else { return nil }
        return url
    }

    private func finish(_ index: Int, missing: Bool = false) {
        guard !closed, let item = plan?.apps[index] else { return }
        running[index] = nil
        let alive = Self.live(item)
        reading.apps[index].running = alive
        reading.apps[index].result = alive ? .confirmed : missing ? .unavailable : .unconfirmed
        if !alive { Activity.record(.warning, .applicationStart, .unavailable) }
        settle()
        changed?()
    }

    private func settle() {
        guard loginPending, running.isEmpty, reading.restoring != .working, let plan else { return }
        loginPending = false
        reading.startup = reading.apps.allSatisfy(\.running)
            && (plan.network == nil || reading.restoring == .confirmed) ? .confirmed : .unconfirmed
    }

    func link(_ network: SystemReading.Network, at now: UInt64) {
        reading.network = network
        reading.networkSample = now
        changed?()
    }

    func tunnel(_ sample: TunnelSample, at now: UInt64) {
        guard now >= reading.tunnelSample else { return }
        reading.tunnel = sample.state
        reading.tunnelSample = now
        if sample.selectedID == nil || selectedID != sample.selectedID { reading.exitMatches = nil }
        if let matches = sample.matches { reading.exitMatches = matches }
        selectedID = sample.selectedID
        changed?()
    }

    private func restore(_ network: SystemPlan.Network, automatic: Bool) {
        guard let cli = Clients.client else { reading.restoring = .unavailable; return }
        reading.restoring = .working
        let until = PacketIO.now + (automatic ? 65_000_000_000 : 15_000_000_000)
        let expected = profileRevision
        let fence = ServiceGate()
        networkFence = fence
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let (result, evidence) = NetworkRefresh.run(network, attempts: automatic ? 30 : 1, current: {
                fence.valid && PacketIO.now < until && (try? ProfileSnapshot.current().revision) == expected
            }, ready: {
                Clients.client == cli && Clients.exitNode().readyToConnect
            }, connect: {
                _ = try BarChild.capture(cli, $0, timeout: 6_000_000_000, limit: 32_768)
            }, read: {
                Clients.exitNode(expected: network.exitNode)
            }, pause: { usleep(2_000_000) })
            let time = PacketIO.now
            DispatchQueue.main.async {
                guard let self, !self.closed else { return }
                self.networkFence = nil
                self.reading.restoring = result
                if let evidence { self.tunnel(evidence, at: time) }
                if result != .confirmed { Activity.record(.warning, .controlFailed, .unconfirmed) }
                self.settle()
                self.refresh?()
                self.changed?()
            }
        }
    }

    func stop() {
        closed = true
        networkFence?.cancel()
        running.removeAll()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }
}
