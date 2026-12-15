// One producer per metric. A logical tick is 100 ms. Provider state changes on
// demand, deadlines or explicit events, never as a side effect of drawing.
package struct FixtureProviders: Sendable {
    private var cache: [Module: SceneMetric] = [:]
    private var sampled: [Module: Int] = [:]
    private var demand = Set<Module>()
    package private(set) var counts: [Module: Int] = [:]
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
        case .mute: muted.toggle(); sampled[.volume] = nil
        case .volume(let delta):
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
        case .memory: return value("\(45 + tick / 20 % 4)%", "Pressure estimate · 8 GiB headroom")
        case .gpu:
            if (30..<60).contains(tick) {
                guard let prior = cache[module], prior.freshness == .current, let at = sampled[module] else {
                    return value("?", "Awaiting the first GPU sample", .unknown)
                }
                return value(prior.value, "Last sample at tick \(at)", .stale)
            }
            if (60..<90).contains(tick) { return value("?", "No driver sample available", .unknown) }
            return value("8%", "Estimated GPU utilization")
        case .disk: return value("58%", "430 GB free · shared APFS fixture")
        case .volume: return value(muted ? "Mute" : "\(volume)%", "Speakers · two-point steps")
        case .network: return value("Wi-Fi", "Wireless link · reachable")
        case .vpn: return value("VPN", "Private tunnel · exit route unverified")
        case .clock: return value("09:\(41 + tick / 600 % 19)", "Local fixture clock · UTC−08")
        case .battery: return value("81%", "External power · 100 W")
        case .sleep:
            return value(sleepAllowed ? "Auto" : "Awake",
                         sleepAllowed ? "Sleep allowed · no assertion" : "Fixture assertion · while plugged in")
        case .workspaces:
            return value("20", "Two user banks · \(desktopQuality.rawValue) inventory", desktopQuality)
        }
    }
}
