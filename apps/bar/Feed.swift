import AudioToolbox
import BarChild
import BarHardware
import BarSession
import CoreAudio
import Darwin
import Foundation
import IOKit.ps
import NativeBar
import MachineServices
import SuiteModel
import SystemConfiguration
import SystemMeters

// One shared cache across all panels. Each provider owns at most one in-flight
// read and one coalesced follow-up. Only the main actor publishes results.
@MainActor
final class Feed {
    typealias Job = ReadingJob
    let modules: Set<Module>
    private let jobs: Set<Job>

    init(modules: Set<Module>) {
        self.modules = modules
        let base = Job.required(modules, maintainsSleep: Clients.hasSleep)
        jobs = Clients.hasSleep ? base.union([.power]) : base
    }

    private struct Batch: Sendable {
        var samples: [Module: Value] = [:]
        var ticks: CPUTicks?
        var output: Output?
        var battery: Battery?
        var awake: PowerReading?
        var request: Hold?
        var clip: ClipState?
        var network: SystemReading.Network?
        var tunnel: TunnelSample?
        var sampled: UInt64 = 0
    }

    private var prior: CPUTicks?
    let machine = Machine()
    var awake: PowerReading { machine.power }
    private(set) var clip: ClipState?
    private(set) var workspaceSamples: UInt64 = 0
    private var inputs: [UInt32] = []
    private var due: [Job: UInt64] = [:]
    private var collecting = Set<Job>()
    private var deferred = Set<Job>()
    private var received = Set<Job>()
    private var epoch: UInt64 = 0
    private var metrics = Metrics()
    private var lastMinute: Int?
    private var network: SCDynamicStore?
    private var networkPending = false
    private var power: CFRunLoopSource?
    private var audio = SoundEvents()

    weak var owner: Panels?
    private(set) var updates: UInt64 = 0
    private(set) var paused = false

    private var connection: RailStream<RailDelivery>?
    private var link = RailLink()
    private var release: UInt64 = 0
    private var attached: UInt64 = 0
    var nativeSource: Bool { link.current(BarChild.now) != nil }

    private func detach(reset: Bool = false) {
        connection?.stop()
        connection = nil
        let published = link.last != nil
        link.disconnect(reset: reset)
        if published { owner?.authorityChanged() }
        if !reset { retryWriter() }
    }

    private func retryWriter() {
        guard !paused, connection == nil, owner?.mode == .login, let attempt = link.next() else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(attempt.milliseconds)) { [weak self] in
            guard let self, link.consume(attempt), !paused, connection == nil else { return }
            pollWriter(BarChild.now)
        }
    }

    private func pollWriter(_ now: UInt64) {
        if connection != nil && now - attached >= 4_000_000_000 && !nativeSource { detach() }
        guard connection == nil, owner?.mode == .login else { return }
        guard let fd = try? RailEndpoint.connectWriter() else { retryWriter(); return }
        attached = now
        release = 0
        connection = RailStream(fd, limit: launcherFrameLimit, lost: { [weak self] in self?.detach() }) { [weak self] delivery in
            guard let self else { return false }
            let rail: NativeRail
            switch delivery {
            case .page(let page): rail = page
            case .launcher(let snapshot):
                if !paused { owner?.launcher.present(snapshot) }
                return true
            case .titles(let titles):
                owner?.launcher.receive(titles)
                return true
            }
            guard !paused else { return false }
            let stamp = BarChild.now
            let changed = link.current(stamp)?.revision != rail.revision
            guard link.receive(rail, displays: inputs, now: stamp) else { return false }
            if changed {
                workspaceSamples &+= 1
                owner?.authorityChanged()
            }
            return true
        }
    }

    func launcher(_ request: LauncherRequest) { connection?.send(["launcher": request]) }

    func select(_ slot: Int, on display: UInt32, now: UInt64) {
        guard let native = link.current(now), let connection,
              native.page.slots(display).contains(slot) else { return }
        release &+= 1
        connection.send(NativeRail.Selection(native, slot: slot, sequence: release, now: now))
    }

    var complete: Bool { received == jobs }
    func values(_ now: UInt64) -> [Module: Value] { metrics.read(at: now).filter { modules.contains($0.key) } }
    func bank(_ id: UInt32, _ now: UInt64) -> Bank {
        guard let native = link.last else { return .unavailable }
        let page = native.page
        return Bank.page(page.slots(id), selected: page.selected, visible: page.visible, occupied: page.occupied,
                         fresh: link.current(now) != nil)
    }

    func reset(_ displays: [UInt32]) {
        epoch &+= 1
        detach(reset: true)
        inputs = displays
        prior = nil
        received.removeAll()
        due.removeAll()
        lastMinute = nil
        metrics = Metrics()
        pulse()
    }

    func pause() {
        paused = true
        detach(reset: true)
        epoch &+= 1
        deferred.removeAll()
    }

    func resume(_ displays: [UInt32]) {
        paused = false
        reset(displays)
    }

    func observe() {
        if jobs.contains(.network) { watchNetwork() }
        if jobs.contains(.audio) {
            audio.onChange = { [weak self] in self?.refresh(.audio) }
            audio.listen(nil)
        }
        guard jobs.contains(.power) || jobs.contains(.sleep) else { return }
        power = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let feed = Unmanaged<Feed>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated {
                feed.refresh(.power)
                feed.refresh(.sleep)
            }
        }, Unmanaged.passUnretained(self).toOpaque())?.takeRetainedValue()
        if let power { CFRunLoopAddSource(CFRunLoopGetMain(), power, .commonModes) }
    }

    func stop() {
        pause()
        if let network { SCDynamicStoreSetDispatchQueue(network, nil) }
        network = nil
        if let power { CFRunLoopSourceInvalidate(power) }
        power = nil
        audio.stop()
        machine.stop()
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

    func pulse() {
        guard !paused else { return }
        let now = BarChild.now
        pollWriter(now)
        let date = Date()
        let minute = Int(date.timeIntervalSince1970 / 60)
        if modules.contains(.clock), minute != lastMinute {
            metrics.set(.clock, .clock(date), at: now)
            lastMinute = minute
        }
        for job in Job.allCases where jobs.contains(job) && now >= due[job, default: 0] {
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
        // Settings may request a one-off reading even if the owner omitted
        // that module. Only visible modules and power policy are scheduled.
        let demand = owner?.mode == .login && (job == .network || job == .exit && Clients.hasVPN)
        guard !paused, jobs.contains(job) || demand else { return }
        guard collecting.insert(job).inserted else { deferred.insert(job); return }
        let epoch = epoch
        let prior = prior, modules = modules
        let live = owner?.mode == .login && owner?.phase == .active
        let maintenance = job == .sleep && Clients.hasSleep && live ? machine.driver : nil
        let hold = machine.desired
        DispatchQueue.global(qos: job == .audio ? .userInitiated : .utility).async {
            let result = Self.sample(job, modules: modules, previous: prior, maintenance: maintenance, hold: hold)
            DispatchQueue.main.async { [weak self] in self?.finish(job, epoch: epoch, result: result) }
        }
    }

    private func finish(_ job: Job, epoch: UInt64, result: Batch) {
        collecting.remove(job)
        guard !paused else { return }
        if self.epoch == epoch, result.awake == nil || result.request == machine.desired {
            if jobs.contains(job) { received.insert(job) }
            updates &+= 1
            if job == .quick { prior = result.ticks }
            if job == .audio { audio.listen(result.output?.device) }
            if job == .clip { clip = result.clip; owner?.refreshClip() }
            if let reading = result.awake { machine.observe(reading, requested: result.request) }
            if owner?.mode == .login {
                if job == .power {
                    let source: PowerReading.Supply = switch result.battery?.supply {
                    case .internalBattery: .battery
                    case .adapter: .adapter
                    case .unknown, nil: .unknown
                    }
                    machine.battery(percent: result.battery?.percent, supply: source, charging: result.battery?.charging,
                                    watts: result.battery?.adapterWatts, at: result.sampled)
                }
                if let network = result.network { machine.link(network, at: result.sampled) }
                if let tunnel = result.tunnel { machine.tunnel(tunnel, at: result.sampled) }
            }
            for (key, value) in result.samples { metrics.set(key, value, at: result.sampled) }
            owner?.updated()
        }
        if deferred.remove(job) != nil { refresh(job) }
    }

    nonisolated private static func sample(_ job: Job, modules: Set<Module>, previous: CPUTicks?,
                                           maintenance: NativePower?, hold: Hold?) -> Batch {
        var result = Batch()
        result.sampled = BarChild.now
        switch job {
        case .quick:
            if modules.contains(.memory) { result.samples[.memory] = .memory(Sensors.memory()) }
            guard modules.contains(.cpu) else { break }
            var base = previous
            if base == nil {
                base = Sensors.cpu()
                usleep(200_000)
            }
            let current = Sensors.cpu()
            result.ticks = current
            let usage = base.flatMap { start in current?.busy(since: start) }
            result.samples[.cpu] = .cpu(usage)
        case .disk: result.samples[.disk] = .disk(Sensors.disk())
        case .gpu: result.samples[.gpu] = .gpu(Hardware.gpu())
        case .network:
            let carrier = Hardware.carrier()
            result.samples[.network] = .network(carrier)
            result.network = switch carrier {
            case .ethernet: .ethernet
            case .wifi: .wifi
            case .offline: .offline
            case nil: .unknown
            }
        case .exit:
            let tunnel = Clients.exitNode()
            result.samples[.vpn] = .vpn(ExitState(tunnel))
            result.tunnel = tunnel
        case .audio:
            result.output = Audio.output()
            result.samples[.volume] = .volume(result.output)
        case .clip:
            result.clip = ClipStore.installed.read()
            result.samples[.clip] = .clip(result.clip)
        case .power:
            result.battery = Sensors.battery()
            result.samples[.battery] = .battery(result.battery)
        case .sleep:
            if let maintenance {
                let reading = maintenance.sample(hold: hold)
                result.request = hold
                result.awake = reading
                result.samples[.sleep] = .sleep(disabled: reading.disabled, timer: reading.hold == nil ? nil : reading.timer(at: result.sampled))
            } else {
                result.samples[.sleep] = .sleep(disabled: Hardware.sleepDisabled())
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
