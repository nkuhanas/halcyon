import AudioToolbox
import BarChild
import BarHardware
import BarSession
import CoreAudio
import CoreGraphics
import Darwin
import Foundation
import IOKit.ps
import NativeBar
import SystemConfiguration
import SystemMeters
import WorkspaceReports

// One shared cache across all panels. Each provider owns at most one in-flight
// read and one coalesced follow-up. Only the main actor publishes results.
@MainActor
final class Feed {
    enum Job: CaseIterable, Sendable {
        case quick, gpu, disk, audio, network, power, sleep, exit, reports

        var interval: UInt64 {
            let seconds: UInt64 = switch self {
            case .quick, .reports: 2
            case .gpu: 3
            case .disk, .sleep: 5
            case .audio: 10
            case .power, .network: 30
            case .exit: 15
            }
            return seconds * 1_000_000_000
        }
    }
    private struct Batch: Sendable {
        var samples: [Module: Value] = [:]
        var ticks: CPUTicks?
        var output: Output?
        var banks: Banks?
        var version: Version?
        var awake: Awake?
        var sampled: UInt64 = 0
    }

    private struct Version: Equatable, Sendable {
        let table, focus: UInt64
    }
    private var prior: CPUTicks?
    private var version: Version?
    private(set) var awake = Awake()
    private(set) var workspaceSamples: UInt64 = 0
    private var inputs: [UInt32] = []
    private var invalidated: UInt64?
    private var due: [Job: UInt64] = [:]
    private var collecting = Set<Job>()
    private var deferred = Set<Job>()
    private var received = Set<Job>()
    private var epoch: UInt64 = 0
    private var metrics = Metrics()
    private var reports: Banks?
    private var reported: UInt64 = 0
    private var lastMinute: Int?
    private var refreshPending = false
    private var observing: DispatchSourceFileSystemObject?
    private var network: SCDynamicStore?
    private var networkPending = false
    private var power: CFRunLoopSource?
    private var audio = SoundEvents()

    weak var owner: Panels?
    private(set) var updates: UInt64 = 0
    private(set) var paused = false

    private var connection: RailStream<NativeRail>?
    private var native: NativeRail?
    private var release: UInt64 = 0
    private var attached: UInt64 = 0
    private var reserved = false
    var nativeActive: Bool { reserved && connection != nil && native?.fresh(BarChild.now) == true }

    // A fenced but stale connection cannot be described as the fallback.
    var nativeSource: Bool? { reserved ? (nativeActive ? true : nil) : false }

    private func detach() {
        connection?.stop()
        connection = nil
        if native != nil { owner?.authorityChanged() }
    }

    private func pollWriter(_ now: UInt64) {
        let held = RailEndpoint.reserved()
        if held != reserved {
            reserved = held
            detach()
            native = nil
            reports = nil
            version = nil
            invalidated = now
            due[.reports] = 0
            owner?.authorityChanged()
        }
        guard held else { return }
        received.insert(.reports)
        observing?.cancel()
        observing = nil
        if connection != nil && now - attached >= 4_000_000_000 && !nativeActive { detach() }
        guard connection == nil, owner?.mode == .login, let fd = try? RailEndpoint.connectWriter() else { return }
        attached = now
        release = 0
        native = nil
        connection = RailStream(fd, lost: { [weak self] in self?.detach() }) { [weak self] rail in
            guard let self, !paused, reserved, rail.accepts(after: native, displays: inputs, now: BarChild.now)
            else { return false }
            let changed = native?.revision != rail.revision
            let stale = !nativeActive
            native = rail
            if changed || stale {
                workspaceSamples &+= 1
                owner?.authorityChanged()
            }
            return true
        }
    }

    /// Return false only when the incumbent actually owns the desktop.
    func routed(_ slot: Int, now: UInt64) -> Bool {
        guard reserved else { return RailEndpoint.reserved() }
        guard let native, native.fresh(now), let connection else { return true }
        release &+= 1
        connection.send(NativeRail.Selection(native, slot: slot, sequence: release, now: now))
        return true
    }

    var complete: Bool { received.count == Job.allCases.count }
    func values(_ now: UInt64) -> [Module: Value] { metrics.read(at: now) }
    func bank(_ id: UInt32, _ now: UInt64) -> Bank {
        if reserved {
            guard let native else { return .unavailable }
            let page = native.page
            let slots = page.slots(id).map { n -> Bank.Slot in
                let style: Bank.Style = page.selected == n ? .focused : page.visible.contains(n) ? .visible
                    : page.occupied.contains(n) ? .occupied : .empty
                return Bank.Slot(n, style)
            }
            let bank = Bank(slots: slots, canNavigate: true, occupancyFresh: true)
            return native.fresh(now) && connection != nil ? bank : bank.stale
        }
        guard let reports, reported <= now else { return .unavailable }
        return reports.bank(id, elapsed: now - reported)
    }

    func reset(_ displays: [UInt32], initial: Bool) {
        epoch &+= 1
        detach()
        native = nil
        inputs = displays
        invalidated = initial ? nil : BarChild.now
        prior = nil
        reports = nil
        version = nil
        received.removeAll()
        due.removeAll()
        lastMinute = nil
        metrics = Metrics()
        pulse()
    }

    func pause() {
        paused = true
        detach()
        epoch &+= 1
        deferred.removeAll()
    }

    func resume(_ displays: [UInt32]) {
        paused = false
        reset(displays, initial: false)
    }

    func observe() {
        watchReports()
        watchNetwork()
        power = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let feed = Unmanaged<Feed>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated {
                feed.refresh(.power)
                feed.refresh(.sleep)
            }
        }, Unmanaged.passUnretained(self).toOpaque())?.takeRetainedValue()
        if let power { CFRunLoopAddSource(CFRunLoopGetMain(), power, .commonModes) }
        audio.onChange = { [weak self] in self?.refresh(.audio) }
        audio.listen(nil)
    }

    func stop() {
        pause()
        observing?.cancel()
        if let network { SCDynamicStoreSetDispatchQueue(network, nil) }
        network = nil
        if let power { CFRunLoopSourceInvalidate(power) }
        power = nil
        audio.stop()
    }

    // A tunnel can stay up across a physical link change. Listen for the
    // routes, interfaces and service order we actually use, including changes
    // behind the VPN. A slow independent read repairs dropped notifications.
    private func watchNetwork() {
        var context = SCDynamicStoreContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                            retain: nil, release: nil, copyDescription: nil)
        let keys = ["State:/Network/Global/IPv4", "Setup:/Network/Global/IPv4"]
        let patterns = ["State:/Network/Interface/en[0-9]+/(Link|IPv4)", "Setup:/Network/Service/[^/]+/Interface"]
        guard let store = SCDynamicStoreCreate(nil, "Halcyon network status" as CFString, { _, _, info in
            guard let info else { return }
            let feed = Unmanaged<Feed>.fromOpaque(info).takeUnretainedValue()
            MainActor.assumeIsolated {
                guard !feed.networkPending, !feed.paused else { return }
                feed.networkPending = true
                DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(125)) { [weak feed] in
                    feed?.networkPending = false
                    feed?.refresh(.network)
                }
            }
        }, &context),
        SCDynamicStoreSetNotificationKeys(store, keys as CFArray, patterns as CFArray),
        SCDynamicStoreSetDispatchQueue(store, .main) else { return }
        network = store
    }

    // The publisher replaces files by rename. Watch its directory, never
    // the old inode. Changes are batched before attempting the checked read.
    private func watchReports() {
        guard observing == nil else { return }
        guard let fd = try? Publication.openDirectory(create: true) else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd,
                                                                eventMask: [.write, .delete, .rename], queue: .main)
        source.setCancelHandler { close(fd) }
        source.setEventHandler { [weak self] in
            guard let self else { return }
            if let flags = self.observing?.data, !flags.intersection([.rename, .delete]).isEmpty {
                self.observing?.cancel()
                self.observing = nil
            }
            guard !self.refreshPending, !self.paused else { return }
            self.refreshPending = true
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(40)) { [weak self] in
                self?.refreshPending = false
                self?.refresh(.reports)
            }
        }
        observing = source
        source.resume()
    }

    func pulse() {
        guard !paused else { return }
        let now = BarChild.now
        pollWriter(now)
        if !reserved && observing == nil { watchReports() }
        let date = Date()
        let minute = Int(date.timeIntervalSince1970 / 60)
        if minute != lastMinute {
            metrics.set(.clock, .clock(date), at: now)
            lastMinute = minute
        }
        for job in Job.allCases where now >= due[job, default: 0] {
            let old = due[job] ?? 0
            // When route notifications are unavailable retain the five-second fallback.
            let interval = job == .network && network == nil ? 5_000_000_000 : job.interval
            due[job] = old > 0 && now - old < interval ? old + interval : now + interval
            refresh(job)
        }
        owner?.updated()
    }

    func resetClock() {
        lastMinute = nil
        pulse()
    }

    func refresh(_ job: Job) {
        guard !paused else { return }
        if job == .reports && reserved { return }
        guard collecting.insert(job).inserted else { deferred.insert(job); return }
        let epoch = epoch
        let prior = prior, inputs = inputs, barrier = invalidated, version = version
        let lastPage = job == .reports ? reports : nil
        let maintenance = job == .sleep && owner?.mode == .login && owner?.phase == .active ? awake : nil
        DispatchQueue.global(qos: job == .reports || job == .audio ? .userInitiated : .utility).async {
            let result = Self.sample(job, previous: prior, displays: inputs, barrier: barrier,
                                     known: version, lastPage: lastPage, maintenance: maintenance)
            DispatchQueue.main.async { [weak self] in self?.finish(job, epoch: epoch, result: result) }
        }
    }

    private func finish(_ job: Job, epoch: UInt64, result: Batch) {
        collecting.remove(job)
        guard !paused else { return }
        if self.epoch == epoch {
            received.insert(job)
            updates &+= 1
            if job == .quick { prior = result.ticks }
            if job == .audio { audio.listen(result.output?.device) }
            // Contradictory or missing evidence immediately withdraws the
            // targets. A fresh publish is required to arm them again.
            if let maintenance = result.awake { awake = maintenance }
            if job == .reports && !reserved && (result.version == nil || version != result.version) {
                version = result.version
                if result.banks != nil { workspaceSamples &+= 1 }
                reports = result.banks
                reported = result.sampled
            }
            for (key, value) in result.samples { metrics.set(key, value, at: result.sampled) }
            owner?.updated()
        }
        if deferred.remove(job) != nil { refresh(job) }
    }

    nonisolated static func builtIn(_ displays: [UInt32]) -> Int? {
        displays.firstIndex { CGDisplayIsBuiltin($0) != 0 }.map { $0 + 1 }
    }

    nonisolated private static func sample(_ job: Job, previous: CPUTicks?, displays: [UInt32],
                                           barrier: UInt64?, known: Version?, lastPage: Banks?,
                                           maintenance: Awake?) -> Batch {
        var result = Batch()
        result.sampled = BarChild.now
        switch job {
        case .quick:
            var base = previous
            if base == nil {
                base = Sensors.cpu()
                usleep(200_000)
            }
            let current = Sensors.cpu()
            result.ticks = current
            let usage = base.flatMap { start in current?.busy(since: start) }
            result.samples = [.cpu: .cpu(usage), .memory: .memory(Sensors.memory())]
        case .disk: result.samples[.disk] = .disk(Sensors.disk())
        case .gpu: result.samples[.gpu] = .gpu(Hardware.gpu())
        case .network: result.samples[.network] = .network(Hardware.carrier())
        case .exit: result.samples[.vpn] = .vpn(Clients.exitNode())
        case .audio:
            result.output = Audio.output()
            result.samples[.volume] = .volume(result.output)
        case .power: result.samples[.battery] = .battery(Sensors.battery())
        case .sleep:
            let disabled = Hardware.sleepDisabled()
            result.samples[.sleep] = .sleep(disabled: disabled)
            if var policy = maintenance {
                policy.maintain(disabled: disabled, at: result.sampled)
                result.awake = policy
            }
        case .reports:
            // A missed rename has a bounded fallback. Re-reading an unchanged
            // file must neither renew it nor enumerate WindowServer again.
            if let report = try? Watcher(Publication.inputs()) {
                let key = Version(table: report.tick, focus: report.focusTick)
                let maxAge = barrier.map { result.sampled > $0 ? result.sampled - $0 : 0 } ?? Watcher.ttl
                if known == key {
                    result.version = key
                } else if report.age < min(maxAge, Watcher.ttl),
                          let note = try? report.project(screenCount: displays.count, builtIn: builtIn(displays),
                                                         live: try? Watcher.windowOwners()),
                          let banks = try? Banks(note, displays: displays, maxAge: maxAge, previous: lastPage) {
                    result.banks = banks
                    result.version = key
                }
            }
        }
        return result
    }
}

@MainActor
private final class SoundEvents {
    private struct Token {
        let id: AudioObjectID
        var address: AudioObjectPropertyAddress
        let callback: AudioObjectPropertyListenerBlock
    }
    var onChange: (() -> Void)?
    private var tokens: [Token] = []
    private var device: AudioObjectID?
    private var queued = false

    func listen(_ next: UInt32?) {
        guard next != device || tokens.isEmpty else { return }
        stop()
        device = next
        add(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice)
        if let next {
            add(next, kAudioDevicePropertyMute)
            add(next, kAudioDevicePropertyVolumeScalar)
            add(next, kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        }
    }

    private func add(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) {
        var address = Audio.address(selector)
        let callback: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self, !self.queued else { return }
                self.queued = true
                DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(35)) { [weak self] in
                    self?.queued = false
                    self?.onChange?()
                }
            }
        }
        if AudioObjectHasProperty(id, &address),
           AudioObjectAddPropertyListenerBlock(id, &address, .main, callback) == noErr {
            tokens.append(Token(id: id, address: address, callback: callback))
        }
    }

    func stop() {
        for var item in tokens {
            AudioObjectRemovePropertyListenerBlock(item.id, &item.address, .main, item.callback)
        }
        tokens.removeAll()
    }
}
