import DesktopCore

// Explicit synthetic input for headless presentation and failure injection.
// The native adapters have no fallback to this source.
package enum InventoryFixture {
    package static func evidence(displays count: Int = 2, at now: Tick = 1_000_000_000) -> InventoryEvidence {
        let primary = DisplayEvidence(
            attachment: 80, number: 1, frame: PointRect(0, 0, 1512, 982), usable: PointRect(0, 38, 1512, 900),
            builtIn: true, main: true, scale: 2, notch: 180)
        let secondary = DisplayEvidence(
            attachment: 81, number: 2, frame: PointRect(-1600, 0, 1600, 1000),
            usable: PointRect(-1600, 25, 1600, 975), builtIn: false, main: false, scale: 1, notch: 0)
        let names = ["Editor", "Terminal", "Files", "Notes", "Monitor"]
        let apps = names.enumerated().map { i, name in
            ObservedApplication(
                process: ProcessIdentity(pid: 100 + Int32(i), birth: 50 + UInt64(i)),
                name: name, access: i == 4 ? .denied : .observed, hidden: false, frontmost: i == 0)
        }
        let frames = [
            PointRect(52, 82, 810, 726), PointRect(700, 110, 730, 470),
            PointRect(810, 600, 640, 274), PointRect(120, 185, 590, 400),
            count == 1 ? PointRect(600, 240, 530, 420) : PointRect(-1380, 150, 970, 580),
        ]
        let metadata = frames.enumerated().map { i, frame in
            ServerWindow(number: 21 + UInt32(i), pid: apps[i].id.pid, frame: frame, onScreen: true)
        }
        var access = frames.prefix(4).enumerated().map { i, frame in
            AccessWindow(token: UInt64(i + 1), pid: apps[i].id.pid, frame: frame, minimized: false, focused: i == 0)
        }
        access.append(AccessWindow(token: 8, pid: apps[3].id.pid, frame: frames[3]))
        return InventoryEvidence(
            sampledAt: now, displays: count == 1 ? [primary] : [primary, secondary],
            applications: apps, server: metadata, access: access)
    }

    package static func desktop(displays: Int = 2) -> DesktopObservation {
        var reducer = InventoryReducer(session: SessionID("shadow.fixture"))
        let input = evidence(displays: displays)
        reducer.commit(input, stamp: Stamp(epoch: 1, sequence: 1), at: input.sampledAt)
        let examples: [RailModule: String] = [
            .cpu: "13%", .memory: "48%", .disk: "63%", .volume: "41%", .network: "Wi-Fi",
            .clock: "09:41", .battery: "81%", .sleep: "AC", .workspaces: "?",
        ]
        let metrics = RailModule.allCases.map { module in
            let value = examples[module]
            let quality: Quality = value == nil || module == .workspaces ? .unavailable : .verified
            return MetricReading(
                module: module, value: value ?? "?", detail: "Synthetic · \(module.rawValue)", quality: quality,
                sampledAt: value == nil ? nil : input.sampledAt, ttl: 60_000_000_000)
        }
        return DesktopObservation(inventory: reducer.snapshot, metrics: metrics, now: input.sampledAt)
    }
}
