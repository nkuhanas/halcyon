// One producer per metric. A logical tick is 100 ms. Provider state changes on
// demand, deadlines or explicit events, never as a side effect of drawing.
package struct FixtureProviders: Sendable {
    private var cache: [Module: SceneMetric] = [:]
    private var sampled: [Module: Int] = [:]
    private var demand = Set<Module>()
    package private(set) var counts: [Module: Int] = [:]
    // One input cut may affect several readings. The tunnel's local status
    // cannot establish reachability, and a sleep preference is not an assertion.
    package struct Conditions: Equatable, Sendable {
        package enum Power: Sendable { case pluggedIn, battery, noBattery }
        package enum Tunnel: Sendable { case connected, starting, offline, failed }
        package var power = Power.pluggedIn
        package var tunnel = Tunnel.connected
        package var link = true
        package var storage = true
        package var highPressure = false
        package var fixedOutput = false
        package var utc = false
        package init() {}
    }

    private var conditions = Conditions()
    package private(set) var outputGeneration: UInt64 = 1
    private var volume = 42
    private var muted = false
    private var sleepAllowed = true
    private var desktopRevision: UInt64 = 0
    private var desktopQuality: Freshness = .current

    package init() {}

    package mutating func subscribe(_ required: Set<Module>) {
        let dropped = demand.subtracting(required)
        for m in dropped { sampled[m] = nil; cache[m] = nil }
        demand = required
    }

    package mutating func observe(_ next: Conditions) {
        if next.fixedOutput != conditions.fixedOutput {
            outputGeneration += 1
            sampled[.volume] = nil
        }
        if next.power != conditions.power {
            sampled[.battery] = nil
            sampled[.sleep] = nil
        }
        if next.link != conditions.link { sampled[.network] = nil }
        if next.tunnel != conditions.tunnel || next.link != conditions.link { sampled[.vpn] = nil }
        if next.storage != conditions.storage { sampled[.disk] = nil }
        if next.highPressure != conditions.highPressure { sampled[.memory] = nil }
        if next.utc != conditions.utc { sampled[.clock] = nil }
        conditions = next
    }

    package var values: [SceneMetric] { Module.allCases.compactMap { cache[$0] } }

    package mutating func update(at tick: Int, revision: UInt64, coverage: Freshness = .current) {
        guard tick >= 0 else { return }
        if revision != desktopRevision || coverage != desktopQuality {
            desktopRevision = revision
            desktopQuality = coverage
            sampled[.workspaces] = nil
        }
        for module in Module.allCases where demand.contains(module) {
            if let previous = sampled[module], tick - previous < interval(module) { continue }
            cache[module] = sample(module, at: tick)
            sampled[module] = tick
            counts[module, default: 0] += 1
        }
    }

    mutating func control(_ action: DesktopAction) throws {
        switch action {
        case .mute:
            guard !conditions.fixedOutput else { throw DesktopFault.fixedOutput }
            muted.toggle()
            sampled[.volume] = nil
        case .volume(let delta):
            guard !conditions.fixedOutput else { throw DesktopFault.fixedOutput }
            guard delta == 2 || delta == -2 else { throw DesktopFault.unsupported }
            volume = min(100, max(0, volume + delta))
            muted = false
            sampled[.volume] = nil
        case .sleep: sleepAllowed.toggle(); sampled[.sleep] = nil
        default: throw DesktopFault.unsupported
        }
    }

    private func interval(_ module: Module) -> Int {
        switch module {
        case .cpu, .memory: 20
        case .gpu: 30
        case .disk, .network, .sleep: 50
        case .volume: 100
        case .vpn: 150
        case .clock, .battery: 300
        case .workspaces: .max
        }
    }

    private func sample(_ module: Module, at tick: Int) -> SceneMetric {
        func value(_ text: String, _ detail: String, _ quality: Freshness = .current) -> SceneMetric {
            SceneMetric(module: module, value: text, detail: detail, freshness: quality)
        }
        switch module {
        case .cpu: return value("\(12 + tick / 20 % 9)%", "Normalized across 10 simulated cores")
        case .memory:
            if conditions.highPressure { return value("94%", "High pressure · 1 GiB estimated headroom") }
            return value("\(45 + tick / 20 % 4)%", "Pressure estimate · 8 GiB headroom")
        case .gpu:
            if (30..<60).contains(tick) {
                guard let prior = cache[module], prior.freshness == .current, let at = sampled[module] else {
                    return value("?", "Awaiting the first GPU sample", .unknown)
                }
                return value(prior.value, "Last sample at tick \(at)", .stale)
            }
            if (60..<90).contains(tick) { return value("?", "No driver sample available", .unknown) }
            return value("8%", "Estimated GPU utilization")
        case .disk:
            if !conditions.storage {
                if let prior = cache[module], prior.freshness == .current {
                    return value(prior.value, "Unavailable volume · last sample", .stale)
                }
                return value("?", "No mounted capacity sample", .unknown)
            }
            return value("58%", "430 GB free · shared APFS fixture")
        case .volume:
            if conditions.fixedOutput { return value("Fixed", "Display audio · level controlled externally") }
            return value(muted ? "Mute" : "\(volume)%", "Speakers · two-point steps")
        case .network:
            return conditions.link ? value("Wi-Fi", "Wireless link · reachable") : value("Down", "No physical link")
        case .vpn:
            switch conditions.tunnel {
            case .starting: return value("Starting", "Waiting for route confirmation")
            case .offline: return value("Off", "No tunnel")
            case .failed: return value("?", "Tunnel status unavailable", .unknown)
            case .connected:
                return value("VPN", conditions.link ? "Private tunnel · exit route unverified"
                                                    : "Tunnel reported up · no usable route")
            }
        case .clock:
            return conditions.utc ? value("17:41", "Fixture clock · UTC") : value("09:41", "Local fixture clock · UTC−08")
        case .battery:
            switch conditions.power {
            case .pluggedIn: return value("81%", "External power · 100 W")
            case .battery: return value("9%", "Low battery · unplugged")
            case .noBattery: return value("N/A", "External power · no battery installed")
            }
        case .sleep:
            if sleepAllowed { return value("Auto", "Sleep allowed · no assertion") }
            if conditions.power == .battery { return value("Auto", "Awake on AC only · no assertion") }
            return value("Awake", "Fixture assertion · while plugged in")
        case .workspaces:
            return value("20", "Two user banks · \(desktopQuality.rawValue) inventory", desktopQuality)
        }
    }
}
