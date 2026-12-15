import DesktopCore

extension RailModule {
    // No public GPU busy counter or passive workspace authority in
    // this boundary. Report those capabilities once per seed.
    package var interval: Tick? {
        let second: Tick = 1_000_000_000
        switch self {
        case .cpu, .memory: return 2 * second
        case .disk, .network, .sleep: return 5 * second
        case .volume: return 10 * second
        case .clock, .battery: return 30 * second
        case .vpn: return 15 * second
        case .gpu, .workspaces: return nil
        }
    }

    package var ttl: Tick { interval.map { $0 * 2 } ?? .max }
}

package struct RailRequest: Equatable, Sendable {
    package let serial: UInt64
    package let modules: Set<RailModule>
    package let at: Tick
}

// One cache for every presentation of the same owner data. All mutations and
// completion checks run on the owner. A sensor receives only the union of due
// providers. No in-flight result can restore a dropped subscription.
package struct SharedRail: Sendable {
    private var subscriptions: [UInt32: Set<RailModule>] = [:]
    private var samples: [RailModule: MetricReading] = [:]
    private var due: [RailModule: Tick] = [:]
    private var serial: UInt64 = 0
    private var withdrawn = Set<RailModule>()
    package private(set) var demand = Set<RailModule>()
    package private(set) var pending: RailRequest?
    package private(set) var counts: [RailModule: UInt64] = [:]

    package init() {}

    @discardableResult
    package mutating func subscribe(_ modules: Set<RailModule>, consumer: UInt32) -> Bool {
        guard modules.isEmpty || subscriptions[consumer] != nil || subscriptions.count < 128 else { return false }
        subscriptions[consumer] = modules.isEmpty ? nil : modules
        let active = subscriptions.values.reduce(into: Set<RailModule>()) { $0.formUnion($1) }
        for item in demand.subtracting(active) {
            samples[item] = nil
            due[item] = nil
            if pending != nil { withdrawn.insert(item) }
        }
        demand = active
        return true
    }

    package mutating func invalidate(_ modules: Set<RailModule>) {
        for module in demand.intersection(modules) {
            if pending?.modules.contains(module) == true { withdrawn.insert(module) }
            due[module] = nil
            if let reading = samples[module] { samples[module] = reading.stale("Change pending") }
        }
    }

    package var nextDue: Tick? {
        guard pending == nil else { return nil }
        return demand.compactMap { item -> Tick? in
            if let time = due[item] { return time == .max ? nil : time }
            return 0
        }.min()
    }

    // An expired value must disappear even when both workers are stalled.
    // This is a publication deadline, not permission to start another read.
    package func nextExpiration(after now: Tick) -> Tick? {
        var next: Tick?
        for reading in samples.values {
            guard let start = reading.sampledAt, reading.ttl < Tick.max - start else { continue }
            let deadline = start + reading.ttl
            if deadline > now { next = min(next ?? .max, deadline) }
        }
        return next
    }

    package mutating func begin(at now: Tick) -> RailRequest? {
        guard pending == nil, serial < .max else { return nil }
        let requested = demand.filter { (due[$0] ?? 0) <= now && due[$0] != .max }
        guard !requested.isEmpty else { return nil }
        serial += 1
        let request = RailRequest(serial: serial, modules: requested, at: now)
        pending = request
        for item in requested { counts[item, default: 0] += 1 }
        return request
    }

    @discardableResult
    package mutating func finish(_ request: RailRequest, readings: [MetricReading], at now: Tick) -> Bool {
        guard request == pending else { return false }
        pending = nil
        defer { withdrawn.removeAll(keepingCapacity: true) }
        let items = readings.count <= RailModule.allCases.count ? readings : []
        for module in request.modules where demand.contains(module) && !withdrawn.contains(module) {
            due[module] = module.interval.map { interval in
                now > Tick.max - interval ? .max : now + interval
            } ?? .max
            let candidates = items.filter { $0.module == module }
            let replacement: MetricReading
            if let value = candidates.first, candidates.count == 1, value.value.utf8.count <= 96,
                value.detail.utf8.count <= 512, value.ttl == module.ttl, request.at <= now,
                value.sampledAt.map({ request.at <= $0 && $0 <= now }) ?? (value.quality == .unavailable)
            {
                replacement = value
            } else {
                replacement = .unknown(module, "Sample missing or invalid")
            }
            if replacement.quality == .unavailable, let prior = samples[module],
                let observed = prior.sampledAt, observed <= now, now - observed < prior.ttl
            {
                samples[module] = prior.stale(replacement.detail)
            } else {
                samples[module] = replacement
            }
        }
        return true
    }

    package func readings(for consumer: UInt32, at now: Tick) -> [MetricReading] {
        guard let requested = subscriptions[consumer] else { return [] }
        return RailModule.allCases.compactMap { module -> MetricReading? in
            guard requested.contains(module) else { return nil }
            guard let value = samples[module] else { return .unknown(module, "Awaiting a sample") }
            if let stamp = value.sampledAt, now < stamp || now - stamp >= value.ttl {
                return .unknown(module, "Sample expired")
            }
            return value
        }
    }
}

extension MetricReading {
    package static func unknown(_ module: RailModule, _ reason: String) -> Self {
        Self(module: module, value: "?", detail: reason, quality: .unavailable, sampledAt: nil, ttl: module.ttl)
    }

    fileprivate func stale(_ reason: String) -> Self {
        guard sampledAt != nil else { return self }
        return Self(module: module, value: value, detail: reason, quality: .stale, sampledAt: sampledAt, ttl: ttl)
    }
}
