import AppKit
import CoreGraphics
import DesktopCore
import Foundation
import Network
import Synchronization
import WindowInventory

// A cancellation barrier shared by the two serial adapter lanes and listener
// callbacks. A retired run cannot complete into a later session.
final class ObservationRun: Sendable {
    private let cancelled = Atomic(false)
    let notify: @MainActor @Sendable (SourceSignal) -> Void

    init(_ notify: @escaping @MainActor @Sendable (SourceSignal) -> Void) { self.notify = notify }
    func cancel() { cancelled.store(true, ordering: .releasing) }
    var retired: Bool { cancelled.load(ordering: .acquiring) }
}

@MainActor
final class NativeSources: ObservationSource {
    private var run: ObservationRun?
    private var registrations: [(NotificationCenter, NSObjectProtocol)] = []
    private var monitor: NWPathMonitor?
    private var path = Link.pending
    // Switching back into native mode can construct a new feed while a
    // cancelled scan is still returning from platform code. Keep admission
    // process-wide and release each lane only on actual completion.
    private static weak var owner: NativeSources?
    private static let reader = NativeSweep()
    private static let metricQueue = DispatchQueue(label: "halcyon.shadow.telemetry", qos: .utility)
    private static var inventoryBusy = false
    private static var metricsBusy = false
    private var telemetry = Telemetry()
    var clock: Tick { NativeSession.now }

    func install(_ onChange: @escaping @MainActor @Sendable (SourceSignal) -> Void) {
        guard run == nil else { return }
        guard Self.owner == nil else { onChange(.sessionLost); return }
        Self.owner = self
        let run = ObservationRun(onChange)
        self.run = run
        let workspace = NSWorkspace.shared.notificationCenter
        func listen(_ center: NotificationCenter, _ name: Notification.Name, _ signal: SourceSignal) {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated {
                    if !run.retired { run.notify(signal) }
                }
            }
            registrations.append((center, token))
        }
        for name in [
            NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
            NSWorkspace.didActivateApplicationNotification, NSWorkspace.didHideApplicationNotification,
            NSWorkspace.didUnhideApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification,
        ] { listen(workspace, name, .inventory) }
        listen(workspace, NSWorkspace.willSleepNotification, .sleep)
        listen(workspace, NSWorkspace.screensDidSleepNotification, .sleep)
        listen(workspace, NSWorkspace.sessionDidResignActiveNotification, .sessionLost)
        listen(.default, NSApplication.didChangeScreenParametersNotification, .displays)
        listen(.default, .NSSystemTimeZoneDidChange, .metrics([.clock]))
    }

    func setDemand(_ modules: Set<RailModule>) {
        guard let run else { return }
        if !modules.contains(.network) {
            stopMonitor()
        } else if monitor == nil {
            let sensor = NWPathMonitor()
            monitor = sensor
            sensor.pathUpdateHandler = { [weak self, weak sensor] current in
                MainActor.assumeIsolated {
                    guard let self, !run.retired, let sensor, self.monitor === sensor else { return }
                    let next = Link(current)
                    guard self.path != next else { return }
                    self.path = next
                    run.notify(.metrics([.network]))
                }
            }
            sensor.start(queue: .main)
        }
    }

    private func stopMonitor() {
        monitor?.pathUpdateHandler = nil
        monitor?.cancel()
        monitor = nil
        path = .pending
    }

    func readInventory(at now: Tick, _ receive: @escaping @MainActor @Sendable (InventoryEvidence) -> Void) {
        guard let run else { return }
        guard !Self.inventoryBusy else {
            receive(.failed(at: now, .unresponsive))
            return
        }
        do {
            // AppKit objects never leave the owning thread. The scan lane
            // handles process birth, CG window metadata and AX round trips.
            let seed = try NativeSeed.read()
            Self.inventoryBusy = true
            Self.reader.submit(seed, at: now, run: run) { [weak self] result in
                Self.inventoryBusy = false
                guard let self, !run.retired, self.run === run else { return }
                guard (try? NativeSeed.read()) == seed else {
                    receive(.failed(at: now, .invalidated))
                    return
                }
                receive(result)
            }
        } catch { receive(.failed(at: now, error)) }
    }

    func readMetrics(_ request: RailRequest, _ receive: @escaping @MainActor @Sendable ([MetricReading]) -> Void) {
        guard let run else { return }
        guard !Self.metricsBusy else { receive([]); return }
        Self.metricsBusy = true
        Self.metricQueue.async { [weak self, telemetry, path] in
            var worker = telemetry
            var samples: [MetricReading] = []
            for module in RailModule.allCases where request.modules.contains(module) {
                let now = NativeSession.now
                guard !run.retired, now >= request.at, now - request.at < 800_000_000 else { break }
                samples.append(worker.sample(module, link: path, at: now))
            }
            DispatchQueue.main.async { [worker, samples] in
                Self.metricsBusy = false
                guard let self, !run.retired, self.run === run else { return }
                self.telemetry = worker
                receive(samples)
            }
        }
    }

    func detach() {
        guard let run else { return }
        run.cancel()
        self.run = nil
        for (center, token) in registrations { center.removeObserver(token) }
        registrations.removeAll()
        stopMonitor()
        telemetry = Telemetry()
        Self.reader.retire()
        if Self.owner === self { Self.owner = nil }
    }
}

extension InventoryEvidence {
    static func failed(at now: Tick, _ issue: InventoryIssue) -> Self {
        Self(sampledAt: now, displays: [], applications: [], server: [], access: [], issues: [issue])
    }
}

struct ApplicationSeed: Equatable, Sendable {
    let pid: Int32
    let name: String
    let regular, hidden, frontmost: Bool
}

struct NativeSeed: Equatable, Sendable {
    let displays: [DisplayEvidence]
    let applications: [ApplicationSeed]

    @MainActor
    static func read() throws(InventoryIssue) -> Self {
        let screens = NSScreen.screens
        guard !screens.isEmpty, screens.count <= InventoryEvidence.maxDisplays else { throw .missingDisplay }
        var panels: [DisplayEvidence] = []
        for screen in screens {
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                throw .missingDisplay
            }
            let number = id.uint32Value
            let bounds = CGDisplayBounds(number)
            let screenRect = screen.frame
            let visible = screen.visibleFrame
            let safe = CGRect(
                x: bounds.minX + (visible.minX - screenRect.minX),
                y: bounds.minY + (screenRect.maxY - visible.maxY),
                width: visible.width, height: visible.height)
            let scale = screen.backingScaleFactor
            guard abs(bounds.width - screenRect.width) < 0.5, abs(bounds.height - screenRect.height) < 0.5,
                (1...8).contains(scale), scale.rounded() == scale,
                let frame = PointRect(bounds), let usable = PointRect(safe) else { throw .geometry }
            var notch = 0
            if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
                let width = right.minX - left.maxX
                if width.isFinite, width > 0, width <= screenRect.width { notch = Int(width.rounded(.up)) }
            }
            // A display-parameter notification always fences these ephemeral
            // aliases. The adapter does not assume a durable hardware serial.
            panels.append(DisplayEvidence(
                attachment: UInt64(number), number: number, frame: frame, usable: usable,
                builtIn: CGDisplayIsBuiltin(number) != 0, main: CGDisplayIsMain(number) != 0,
                scale: Int(scale), notch: notch, mirrored: CGDisplayIsInMirrorSet(number) != 0))
        }
        let running = NSWorkspace.shared.runningApplications
        var apps: [ApplicationSeed] = []
        for app in running where !app.isTerminated && app.processIdentifier != getpid()
            && app.processIdentifier > 0 && app.activationPolicy != .prohibited
        {
            guard apps.count < InventoryEvidence.maxApplications else { throw .truncated }
            let text = app.localizedName ?? "Application"
            let safe = text.unicodeScalars.prefix(80).filter { !CharacterSet.controlCharacters.contains($0) }
            apps.append(ApplicationSeed(
                pid: app.processIdentifier, name: String(String.UnicodeScalarView(safe)),
                regular: app.activationPolicy == .regular, hidden: app.isHidden, frontmost: app.isActive))
        }
        return NativeSeed(
            displays: panels.sorted { $0.number < $1.number }, applications: apps.sorted { $0.pid < $1.pid })
    }
}

extension PointRect {
    init?(_ frame: CGRect) {
        guard !frame.isNull, !frame.isInfinite, !frame.isEmpty,
            [frame.minX, frame.minY, frame.maxX, frame.maxY].allSatisfy({ $0.isFinite && abs($0) <= 8_388_608 })
        else { return nil }
        let x = Int(frame.minX.rounded()), y = Int(frame.minY.rounded())
        self.init(x, y, Int(frame.maxX.rounded()) - x, Int(frame.maxY.rounded()) - y)
        if !valid { return nil }
    }
}
