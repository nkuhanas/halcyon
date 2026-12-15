import DesktopCore
import WindowPlanner
import OfflineDesktop

func applications() throws {
    var session = DesktopSession(scenario: .workflow)
    let before = session.yazi
    try advance(&session, to: 7)
    let addr = SimulatedYazi.target
    let selected = session.yazi.tabs[addr]
    try check(selected?.loaded == true && selected?.hover == "Design review.md"
                && selected?.selection == ["README.md"], "Yazi cold hover")
    try check(session.scene.displays[0].windows.first { $0.app == .yazi }?.tab == selected,
              "shell lost exact target")
    for (id, prior) in before.tabs where id != addr {
        try check(session.yazi.tabs[id] == prior, "unrelated tab changed")
    }
    var yazi = before
    try check(!yazi.reveal(.init(2, birth: 8, tab: 3), directory: SimulatedYazi.directory,
                            item: SimulatedYazi.item), "stale receiver generation")
    try check(!yazi.reveal(addr, directory: "/work/Archive", item: SimulatedYazi.item), "same name wrong parent")
    try check(!yazi.reveal(addr, directory: SimulatedYazi.directory, item: "missing"), "dummy file")
    try check(yazi == before, "failed target changed tabs")
    try check(!yazi.reveal(addr, directory: SimulatedYazi.directory, item: SimulatedYazi.item, ignore: true),
              "ignored reveal falsely verified")
    try check(yazi.reveal(addr, directory: SimulatedYazi.directory, item: "Notes, Δ.md"), "Unicode path")
    try advance(&session, to: 13)
    let selection = session.selectedWindow
    let original = session.state.trees[nine]!
    try advance(&session, to: 18)
    try check(session.state.selected == fourteen && session.selectedWindow == selection, "late focus steal")
    let arrived = session.state.trees[nine]!.members.subtracting(original.members)
    try check(arrived.count == 1 && arrived.first!.process >= 10_000, "missing delayed instance")
    try check(session.platform.confirmed.windows.contains {
        $0.id.id == arrived.first?.id && $0.space == nine && $0.visibility == .visible
    }, "wrong placement after navigation")
    try advance(&session, to: 26)
    try check(session.scene.task.contains("detached") && session.state.trees[fourteen]?.members.count == 1,
              "presentation removal")
    try advance(&session, to: 42)
    try check(session.taskProgress == 42 && session.scene.task.contains("running"), "task stopped on close")
    session.send(.run(.terminal))
    try check(session.scene.task.contains("pane 3") && session.scene.selectedSlot == 9, "tmux reattachment")
    try advance(&session, to: 120)
    session.send(.run(.ghostty))
    try check(session.scene.events.first?.status == .verified, "late ticket remained pending forever")

    // Same-slot navigation is still new owner intent. Closing the anchor
    // does not move a delayed arrival or restore an old attention ticket.
    var repeated = DesktopSession(scenario: .workflow)
    try advance(&repeated, to: 10)
    repeated.send(.run(.close))
    try advance(&repeated, to: 12)
    repeated.send(.run(.select(9)))
    repeated.send(.run(.select(9)))
    let current = repeated.selectedWindow, nav = repeated.state.version.navigation
    try advance(&repeated, to: 18)
    try check(repeated.selectedWindow == current && repeated.state.version.navigation == nav
              && repeated.state.trees[nine]?.members.filter({ $0.process >= 10_000 }).count == 1,
              "stale ticket interrupted same-slot navigation")
    for reattach in [false, true] {
        var superseded = DesktopSession(scenario: .workflow)
        try advance(&superseded, to: 25)
        superseded.send(.run(.terminal))
        if reattach { superseded.send(.run(.terminal)) }
        let state = superseded.state, writes = superseded.platformWrites
        try advance(&superseded, to: 26)
        try check(superseded.state == state && superseded.platformWrites == writes
                  && superseded.scene.task.contains(reattach ? "pane 3" : "detached"),
                  "script toggled the owner's replacement terminal")
    }
    var empty = DesktopSession(scenario: .workflow)
    try advance(&empty, to: 39)
    empty.send(.run(.select(4)))
    empty.send(.run(.ghostty))
    empty.send(.run(.select(9)))
    empty.send(.run(.select(4)))
    let generation = empty.state.version.navigation
    try advance(&empty, to: 47)
    try check(empty.state.version.navigation == generation && empty.selectedWindow != nil
              && empty.scene.events.first?.detail.contains("first tile selected locally") == true,
              "first leaf was mistaken for an attention grant")

    var negative = DesktopSession()
    negative.send(.run(.fault))
    negative.send(.run(.yazi))
    try check(negative.yazi == before && negative.scene.events.first?.status == .refused, "hidden failed reveal")
}

func controlParity() throws {
    let initial = DesktopSession().scene
    try check(initial.chords.count == 83 && Set(initial.chords.map(\.position)).count == 83, "position collisions")
    try check(Set(initial.chords.map(\.transport)).count == 56 && Set(initial.chords.map(\.action)).count == 56,
              "receiver collisions")
    try check(initial.chords.compactMap(\.warning).count == 4, "unsupported launches")
    for route in initial.chords {
        guard let descriptor = initial.actions.first(where: { $0.title == route.action }) else {
            throw CheckFailure("missing action \(route.position)")
        }
        var key = DesktopSession(), click = DesktopSession()
        key.send(.chord(route.position))
        click.send(.invoke(descriptor.id))
        try check(key.scene == click.scene && key.state == click.state, "divergent chord \(route.position)")
        if route.warning != nil {
            try check(key.scene.events.first?.status == .refused && key.platformWrites == 0, "unsupported effect")
        }
    }
    for n in 1...20 {
        var s = DesktopSession()
        let source = n == 9 ? 14 : 9
        s.send(.invoke("workspace.\(source)"))
        guard let win = s.selectedWindow else { throw CheckFailure("empty source") }
        s.send(.invoke("send.\(n)"))
        try check(s.scene.selectedSlot == source && s.state.trees[SpaceID("owner.\(n)")]?.members.contains(win) == true,
                  "followed or dropped \(n)")
        s.send(.run(.select(n)))
        let nav = s.state.version.navigation
        s.send(.invoke("workspace.\(n)"))
        try check(s.scene.selectedSlot == n && s.state.version.navigation > nav, "slot \(n) or repeated selection")
    }
    var clip = DesktopSession()
    clip.send(.run(.select(14)))
    clip.send(.run(.float))
    let original = clip.state.trees[fourteen]?.bounds
    clip.send(.run(.secondary))
    clip.send(.run(.secondary))
    try check(clip.state.trees[fourteen]?.bounds == original && clip.readback == clip.platform.confirmed
              && clip.scene.displays[1].generation == 3, "dock cycle clipped floating terminal")

    var s = DesktopSession()
    let initialState = s.state
    for command: DesktopCommand in [.run(.select(0)), .invoke("unregistered"), .chord(525), .run(.pick(999))] {
        s.send(command)
        try check(s.state == initialState && s.platformWrites == 0 && s.scene.events.first?.status == .refused,
                  "invalid command")
    }
    s.send(.run(.solo))
    s.send(.run(.newWindow))
    try check(s.scene.displays.first?.windows.count == 1 && s.scene.selectedWindow == 1, "arrival masked")
    s.send(.run(.solo))
    try check(s.scene.displays.first?.windows.count == 3, "late arrival lost during restore")
}

func providerCoverage() throws {
    var cold = FixtureProviders()
    cold.subscribe([.gpu])
    cold.update(at: 30, revision: 1)
    try check(cold.values.first?.freshness == .unknown, "invented last known GPU sample")
    var p = FixtureProviders()
    p.update(at: 0, revision: 1)
    try check(p.counts.isEmpty, "no demand")
    p.subscribe(Set(Module.allCases))
    p.update(at: 0, revision: 1)
    for _ in 0..<200 { p.update(at: 0, revision: 1) }
    try check(p.values.count == 11 && p.counts.values.allSatisfy { $0 == 1 }, "per-consumer polling")
    p.update(at: 30, revision: 2)
    try check(p.values.first { $0.module == .gpu }?.freshness == .stale, "last good GPU")
    p.update(at: 60, revision: 3)
    try check(p.values.first { $0.module == .gpu }?.freshness == .unknown, "missing GPU")
    p.subscribe([])
    let counts = p.counts
    p.update(at: 1_000_000, revision: 99)
    try check(counts == p.counts && p.values.isEmpty, "invisible work")
    var session = DesktopSession()
    let sampled = session.providers.counts
    for _ in 0..<120 { session.send(.tick) }
    try check(sampled == session.providers.counts && session.tick == 0, "paused clock")
    func reading(_ m: Module) -> String? { session.scene.metrics.first { $0.module == m }?.value }
    session.send(.run(.mute))
    try check(reading(.volume) == "Mute", "muting")
    for _ in 0..<80 { session.send(.run(.volume(2))) }
    session.send(.run(.sleep))
    try check(reading(.volume) == "100%" && reading(.sleep) == "Awake" && session.platformWrites == 0,
              "unbounded volume or effectful telemetry")
    try check(session.scene.events.count == 64, "activity retention")

    // Demand, device, transport and application status are independent. Inject
    // two changes in the same turn and require one new sample per dirty module.
    var fixtures = FixtureProviders()
    fixtures.subscribe(Set(Module.allCases))
    fixtures.update(at: 0, revision: 1)
    var facts = FixtureProviders.Conditions()
    facts.storage = false
    facts.tunnel = .offline
    fixtures.observe(facts)
    facts.link = false
    fixtures.observe(facts)
    fixtures.update(at: 1, revision: 1)
    func metric(_ m: Module) -> SceneMetric? { fixtures.values.first { $0.module == m } }
    for m in Module.allCases {
        let changed = [.network, .vpn, .disk].contains(m)
        try check(fixtures.counts[m] == (changed ? 2 : 1), "duplicate or missed hardware event")
    }
    try check(metric(.disk)?.freshness == .stale && metric(.network)?.value == "Down"
              && metric(.vpn)?.value == "Off", "mixed sources")
    fixtures.update(at: 51, revision: 1)
    try check(metric(.disk)?.freshness == .unknown, "unavailable volume renewed itself")
    fixtures.subscribe([])
    fixtures.observe(.init())
    fixtures.subscribe([.disk])
    fixtures.update(at: 52, revision: 1)
    try check(metric(.disk)?.freshness == .current && fixtures.values.count == 1, "resubscribe from stale sample")

    session = DesktopSession(scenario: .recovery)
    session.send(.run(.sleep))
    session.send(.run(.volume(2)))
    try advance(&session, to: 45)
    let before = session.platformWrites
    try check(reading(.sleep) == "Auto" && reading(.battery) == "9%" && reading(.clock) == "17:41"
              && reading(.memory) == "94%" && reading(.network) == "Down" && reading(.vpn) == "VPN"
              && session.scene.metrics.first { $0.module == .vpn }?.detail.contains("no usable route") == true,
              "status misrepresented power or exit reachability")
    for control in [DesktopAction.volume(2), .mute] {
        session.send(.run(control))
        try check(session.scene.events.first?.status == .refused && reading(.volume) == "Fixed",
                  "fixed output accepted volume")
    }
    try advance(&session, to: 60)
    try check(reading(.battery) == "N/A" && reading(.vpn) == "?" && reading(.sleep) == "Awake",
              "absent battery or failed VPN")
    try advance(&session, to: 75)
    try check(reading(.volume) == "44%" && session.scene.outputGeneration == 3 && reading(.vpn) == "Starting",
              "reconnected speakers inherited refused changes")
    try advance(&session, to: 90)
    try check(reading(.clock) == "09:41" && reading(.disk) == "58%" && reading(.vpn) == "VPN"
              && before == session.platformWrites, "provider read caused platform execution")
}

func reflowDuringRevocation() throws {
    var s = DesktopSession()
    s.send(.run(.allocate))
    s.send(.run(.select(14)))
    for id: UInt64 in [3, 3, 14, 3, 4, 4, 18] {
        s.send(.run(.pick(id)))
        s.send(.run(.split(.right)))
    }
    try check(s.state.trees[fourteen]?.members.count == 9, "balanced minimum fixture")
    s.send(.run(.revoke))
    try check(s.cleanupPending && !s.activeLease && s.scene.lease.widget == nil
              && s.broker.reservations == 0, "infeasible reflow failed to revoke first")
    s.send(.run(.close))
    s.send(.run(.close))
    s.send(.run(.recover))
    try check(!s.cleanupPending && s.state.allocations.isEmpty
              && s.readback == s.platform.confirmed, "unable to reflow after freeing space")
}
