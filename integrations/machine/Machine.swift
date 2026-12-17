import BarHardware
import DesktopProfile
import Foundation
import HalcyonActivity
import HalcyonEvents
import SuiteLink
import SuiteModel

/// One owner per login bar. UI changes and periodic observations commit
/// on the main actor. Both authorization and IOKit work run elsewhere.
@MainActor package final class Machine {
    private let host = ServiceHost<MachineAction, MachineReading>()
    private let startup = Startup()
    private var toggle: ServiceGate?
    private var expiry: DispatchWorkItem?
    private var revision: String?
    private var refreshed: UInt64 = 0
    private var permitsPower = false
    package let driver = NativePower()
    package var available: () -> Bool = { false }
    package var refresh: (_ all: Bool) -> Void = { _ in }
    package var changed: () -> Void = {}
    package private(set) var power = PowerReading()
    package private(set) var desired: Hold?

    package init() {}

    package func start(_ snapshot: ProfileSnapshot) {
        guard revision == nil else { return }
        revision = snapshot.revision
        permitsPower = snapshot.profile.integrations.contains(.sleepMode)
        if !permitsPower { power.state = .unmanaged }
        startup.changed = { [weak self] in self?.publish() }
        startup.refresh = { [weak self] in self?.refresh(true) }
        startup.start(snapshot)
        do {
            try host.listen(.machine, revision: snapshot.revision) { [weak self] role, action, deadline in
                guard role.allows(action) else { return nil }
                return DispatchQueue.main.sync {
                    MainActor.assumeIsolated {
                        guard let self, PacketIO.now < deadline, self.accept(action) else { return nil }
                        var value = MachineReading()
                        value.power = self.power
                        value.system = self.startup.reading
                        if role == .input { value.system.apps = [] }
                        return value
                    }
                }
            }
        } catch { Activity.record(.warning, .controlFailed, .unavailable) }
        publish()
    }

    package func stop() {
        revision = nil
        invalidate()
        expiry?.cancel()
        startup.stop()
        host.stop()
        // Exit also drops all owned IOPM assertions.
        DispatchQueue.global(qos: .utility).async { [driver] in driver.stop() }
    }

    package func invalidate() { toggle?.cancel() }

    private func publish() {
        changed()
        EventSignal(.machineStatus).publish()
    }

    package func observe(_ sample: PowerReading, requested: Hold?) {
        guard permitsPower, revision != nil, requested == desired, sample.sampled >= power.sampled else { return }
        let previous = power
        power = sample
        power.change = previous.change
        if sample.sampled < previous.batterySample || sample.sampled - previous.batterySample < 45_000_000_000 {
            power.percent = previous.percent
            power.supply = previous.supply
            power.charging = previous.charging
            power.adapterWatts = previous.adapterWatts
            power.batterySample = previous.batterySample
        }
        if let desired, desired.expired(PacketIO.now) { self.desired = nil }
        if power.state == .unconfirmed && previous.state != .unconfirmed {
            Activity.record(.warning, .displayGuard, .unconfirmed)
        }
        publish()
    }

    package func battery(percent: Int?, supply: PowerReading.Supply, charging: Bool?, watts: Int?, at time: UInt64) {
        guard time >= power.batterySample else { return }
        power.percent = percent
        power.supply = supply
        power.charging = charging
        power.adapterWatts = watts
        power.batterySample = time
        publish()
    }

    package func link(_ network: SystemReading.Network, at now: UInt64) { startup.link(network, at: now) }
    package func tunnel(_ report: TunnelSample, at now: UInt64) { startup.tunnel(report, at: now) }

    @discardableResult
    package func accept(_ action: MachineAction) -> Bool {
        guard revision != nil, available() else { return false }
        let now = PacketIO.now
        switch action {
        case .status: return true
        case .refresh:
            if now >= refreshed + 1_000_000_000 {
                refreshed = now
                refresh(true)
            }
            return true
        case .keyboardToggle, .setSleepDisabled:
            guard permitsPower, toggle == nil, let current = power.disabled, now >= power.sampled,
                  now - power.sampled < 15_000_000_000 else { return false }
            if case .setSleepDisabled(let expected) = action, expected != current { return false }
            let fence = ServiceGate()
            toggle = fence
            power.change = .working
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let result = fence.valid ? NativePower.setSleepDisabled(expected: current) : .changed
                DispatchQueue.main.async {
                    guard let self, self.toggle === fence, self.revision != nil else { return }
                    self.toggle = nil
                    self.power.change = result
                    if result != .confirmed { Activity.record(.warning, .controlFailed, .unconfirmed) }
                    self.refresh(false)
                    self.publish()
                }
            }
        case .keepAwake(let kind, let duration):
            guard permitsPower, power.fresh(at: now), power.disabled == false, toggle == nil, desired == nil
            else { return false }
            setHold(Hold(kind: kind, duration: duration, now: now))
        case .endHold(let id):
            guard desired?.id == id else { return false }
            setHold(nil)
        case .launch, .restoreNetwork, .setLogin:
            return startup.accept(action)
        }
        publish()
        return true
    }

    private func setHold(_ next: Hold?) {
        expiry?.cancel()
        expiry = nil
        desired = next
        power.hold = next
        power.state = .checking
        if let next, let deadline = next.deadline {
            let job = DispatchWorkItem { [weak self] in
                guard let self, desired == next, revision != nil else { return }
                setHold(nil)
                publish()
            }
            expiry = job
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(deadline - min(deadline, PacketIO.now)) / 1e9,
                                          execute: job)
        }
        refresh(false)
    }
}
