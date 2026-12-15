import CoreGraphics
import DesktopCore
import DesktopPresentation
import Foundation
import OfflineDesktop
import ShadowPlanning
import WindowInventory

// The two workbenches run in a memory bitmap. The source for the observer
// lifecycle tests is a disposable value feed with a manually advanced clock.
extension Checks {
    @MainActor
    static func verifyShadow() throws {
        for (w, h, scale) in [(1040, 660, 1), (1296, 784, 2), (1199, 717, 1), (1200, 660, 1)] {
            let runner = try Checks(canvas: Bitmap(width: w, height: h, scale: scale), supportsShadow: true)
            try runner.shadowWorkflow()
            try runner.manualDelegation()
            try runner.inFlightRevocation()
            try Checks(canvas: runner.canvas, supportsShadow: true).draftUpdates()
        }
        try Checks(canvas: Bitmap(), supportsShadow: true).observationLifecycle()
        try Checks(canvas: Bitmap()).inputOrdinals()
        try Checks(canvas: Bitmap(), supportsShadow: true).fencesAndWorkflow()
        try Checks(canvas: Bitmap(width: 1040, height: 660), supportsShadow: true).largeInventory()
        try Checks(canvas: Bitmap()).timingAccounting()
        print("PASS · shadow fixtures, refusals, stale gestures, isolated sources, owner input, holds and new work")
    }

    static func renderShadow(to directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let runner = try Checks(canvas: Bitmap(), supportsShadow: true)
        func write(_ name: String) throws {
            runner.view.hover(nil)
            runner.canvas.draw(runner.view)
            try runner.canvas.write(directory.appendingPathComponent(name + ".png"))
            print("Rendered \(name) from synthetic evidence")
        }
        try runner.shadowWorkflow(write)
        try runner.manualDelegation(write)
        try runner.inFlightRevocation(write)
        let small = try Checks(canvas: Bitmap(width: 1040, height: 660), supportsShadow: true)
        try small.shadowWorkflow { name in
            guard name == "shadow-neighbors" else { return }
            small.view.hover(nil)
            small.canvas.draw(small.view)
            try small.canvas.write(directory.appendingPathComponent("shadow-compact.png"))
            print("Rendered shadow-compact from synthetic evidence")
        }
    }

    private func shadowWorkflow(_ write: (String) throws -> Void = { _ in }) throws {
        canvas.draw(view)
        let initial = scene
        try invariant()
        try click(.open(.source))
        try invariant()
        try write("shadow-source")
        try click(.mode(.fixture))
        try invariant()
        guard let model = view.shadow, model.source == .fixture, let snapshot = model.scene.snapshot,
              let first = snapshot.windows.first(where: \.eligible),
              let blocked = snapshot.windows.first(where: { $0.match == .ambiguous })
        else { throw PreviewError("Missing synthetic shadow inventory") }
        let primary = snapshot.windows.filter { $0.eligible && $0.display == first.display }
        try require(primary.count >= 3 && snapshot.displays.count == 2 && !snapshot.completeMembership,
                    "Shadow fixture does not exercise partial coverage")
        let slotActions = view.targets.filter { if case .plan(.slot) = $0.action { true } else { false } }
        try require(slotActions.count == 20, "Missing shadow workspace slots")
        if let display = snapshot.displays.first(where: \.builtIn) {
            let width = CGFloat(display.notch) / CGFloat(display.frame.width) * canvas.size.width
            let cutout = CGRect(x: (canvas.size.width - width) / 2, y: 76, width: width, height: 34)
            try require(slotActions.allSatisfy { !$0.frame.intersects(cutout) }, "Shadow notch covers workspace slot")
        }
        try require(!view.key(.commands) && !view.key(.input) && !view.key(.step), "Shadow ran a simulator command")
        view.send(.run(.secondary))
        try require(scene == initial && !view.needsClock, "Simulator changed under inspection")
        try click(.plan(.split(.right)))
        try require(model.scene.phase == .withheld && model.scene.rows.isEmpty, "Unchecked split was proposed")
        try click(.plan(.toggle(first.id)))
        let second = primary[1]
        try click(.plan(.toggle(second.id)))
        try click(.plan(.split(.right)))
        try invariant()
        let proposed = model.scene
        try require(proposed.phase == .proposed && proposed.selected == [first.id, second.id]
                    && proposed.rows.count == 2 && proposed.rows.allSatisfy { $0.changed && $0.proposed != nil }
                    && proposed.snapshot == snapshot, "Initial draft changed observed geometry")
        try write("shadow-split")
        try click(.open(.move))
        try click(.plan(.move(.left)))
        try require(model.scene.phase == .withheld && model.scene.rows == proposed.rows
                    && model.scene.tree == proposed.tree, "Refused move destroyed a prior proposal")
        try write("shadow-refusal")
        try click(.plan(.toggle(blocked.id)))
        try require(model.scene.phase == .withheld && model.scene.selected == proposed.selected
                    && !model.scene.reason.isEmpty, "Ambiguous match did not explain refusal")
        try click(.open(.observedWindow(blocked.id)))
        try invariant()
        try write("shadow-evidence")
        try press(.escape)
        try click(.plan(.select(second.id)))
        try click(.plan(.toggle(primary[2].id)))
        try require(model.scene.phase == .choosing && model.scene.rows[2].proposed == nil
                    && model.scene.rows[1] == proposed.rows[1], "Late arrival erased the proposed anchor")
        try click(.plan(.split(.down)))
        try require(model.scene.phase == .proposed && model.scene.rows.count == 3
                    && model.scene.rows.first { $0.id == first.id }?.proposed == proposed.rows.first { $0.id == first.id }?.proposed,
                    "Local draft insertion changed an unrelated leaf")
        try write("shadow-neighbors")
        let tree = model.scene.tree
        try click(.plan(.solo))
        try require(model.scene.rows.filter(\.masked).count == 2, "Draft solo did not preserve hidden siblings")
        try click(.plan(.solo))
        try require(model.scene.tree == tree && model.scene.rows.allSatisfy { !$0.masked }, "Draft solo lost the tree")
        try click(.plan(.float))
        try require(model.scene.rows.filter(\.floating).count == 1, "Draft float failed")
        try click(.plan(.float))
        try click(.plan(.resize(5)))
        try require(model.scene.phase == .proposed && model.scene.tree != tree, "Draft resize was unavailable")
        try click(.open(.move))
        try invariant()
        try click(.plan(.move(.down)))
        try click(.plan(.slot(14)))
        try click(.plan(.split(.right)))
        try require(model.scene.phase == .proposed && model.scene.rows.allSatisfy { ($0.proposed?.x ?? 0) < 0 },
                    "Bank 2 lost the negative display origin")
        try write("shadow-secondary")
        for panel: Panel in [.inventory, .readings, .proposal] {
            try click(.open(panel))
            try invariant()
            try require(view.targets.allSatisfy { if case .dispatch = $0.action { false } else { true } },
                        "Read-only inspector exposed an effect")
            try write(panel == .inventory ? "shadow-displays" : panel == .readings ? "shadow-providers" : "shadow-plan")
            try press(.escape)
        }
        try click(.plan(.clear))
        try require(model.scene.selected.isEmpty && model.scene.tree.isEmpty, "Clear retained a layout")
        try click(.mode(nil))
        try require(view.shadow == nil && scene == initial, "Closing the draft affected the simulator")
    }

    private func manualDelegation(_ write: (String) throws -> Void = { _ in }) throws {
        view.send(.scenario(.sandbox))
        canvas.draw(view)
        try click(.dispatch(.run(.allocate)))
        let lease = scene.lease.generation
        try require(scene.lease.active && scene.lease.widget != nil, "Missing scoped workspace")
        for _ in 0..<6 { try press(.input) }
        try click(.dispatch(.ownerInput))
        try require(scene.tick == 0 && scene.inputs.attempted == 7 && scene.inputs.delivered == 7,
                    "Manual editorial input advanced the clock or missed the receiver")
        try click(.open(.agent))
        try click(.dispatch(.run(.agentFault)))
        try require(scene.lease.quarantined == 3 && scene.lease.outstanding == 0,
                    "Partial sibling layout did not expose all holds")
        guard let unknown = scene.events.first(where: { $0.status == .unknown }) else {
            throw PreviewError("Missing unknown-effect receipt")
        }
        try press(.input)
        try write("agent-holds")
        try click(.dispatch(.run(.revoke)))
        try require(!scene.lease.active && scene.lease.widget == nil && scene.lease.quarantined > 0,
                    "Revoke lost the hold or retained a private widget")
        try require(scene.lease.summary == "0 verified · 1 unknown · 0 cancelled"
                    && scene.events.first?.status == .pending, "Fencing conflated cleanup and agent outcomes")
        try write("agent-fenced")
        try click(.dispatch(.run(.recover)))
        try require(scene.lease.quarantined == 0 && scene.events.contains(unknown), "Recovery rewrote uncertainty")
        try click(.dispatch(.run(.allocate)))
        try click(.open(.agent))
        try invariant()
        try click(.dispatch(.run(.agentArrange)))
        try press(.input)
        try require(scene.lease.active && scene.lease.generation != lease && scene.events.contains(unknown)
                    && scene.events.first?.status == .verified && scene.events.first?.title == "Agent layout"
                    && scene.lease.outstanding == 0 && scene.lease.quarantined == 0 && scene.inputs.delivered == 9,
                    "Fresh work failed or disturbed the owner")
        try write("agent-new-work")
    }

    private func inFlightRevocation(_ write: (String) throws -> Void = { _ in }) throws {
        view.send(.scenario(.sandbox))
        canvas.draw(view)
        try click(.dispatch(.run(.allocate)))
        try click(.open(.agent))
        try require(view.inspection?.models.map(\.window) == [11, 12, 13], "Missing scoped inspector")
        try click(.dispatch(.run(.agentDelay)))
        for _ in 0..<4 { try press(.input) }
        let original = scene.lease.generation
        try require(scene.inputs.delivered == 4 && scene.lease.outstanding == 1, "Pending edit blocked primary")
        try click(.open(.agent))
        try invariant()
        try require(view.inspection?.latestStatus == "issued" && view.inspection?.awaitingReadback == true,
                    "Missing pending receipt")
        try write("agent-pending")
        // A press beginning before the authority change cannot finish this layout.
        let point = try center(.dispatch(.run(.agentFinish)))
        view.mouseDown(point)
        view.send(.run(.revoke))
        canvas.draw(view)
        view.mouseUp(point)
        try require(view.inspection == nil && !scene.lease.active && scene.lease.widget == nil
                    && scene.lease.quarantined == 3 && scene.lease.outstanding == 0, "Stale control or scope survived")
        try click(.dispatch(.run(.recover)))
        try click(.dispatch(.run(.allocate)))
        try click(.open(.agent))
        try require(view.inspection?.latestStatus == nil && scene.lease.generation != original, "Retired receipt leaked")
        try click(.dispatch(.run(.agentEdit)))
        try press(.input)
        try click(.open(.agent))
        try invariant()
        try require(view.inspection?.sequence == 1 && view.inspection?.latestStatus == "verified"
                    && scene.inputs.delivered == 5 && scene.lease.quarantined == 0, "No verified edit on return")
        try write("agent-scope")
        try click(.dispatch(.run(.agentDelay)))
        try click(.open(.agent))
        try click(.dispatch(.run(.agentFinish)))
        try require(scene.events.first?.status == .verified, "Manual finish failed")
        try click(.dispatch(.run(.revoke)))
    }

    private func draftUpdates() throws {
        let full = try Bitmap(width: Int(canvas.size.width), height: Int(canvas.size.height),
                              scale: canvas.context.width / Int(canvas.size.width))
        guard let pixels = canvas.context.data, let reference = full.context.data else {
            throw PreviewError("Missing offscreen pixels")
        }
        canvas.draw(view)
        try click(.open(.source))
        try click(.mode(.fixture))
        guard let windows = view.shadow?.scene.snapshot?.windows.filter(\.eligible) else {
            throw PreviewError("No draft rows")
        }
        for row in windows.prefix(2) { try click(.plan(.toggle(row.id))) }
        try click(.plan(.split(.right)))
        func compare(_ damage: [CGRect]?) throws {
            try require(damage != nil, "Missed a local redraw")
            canvas.draw(view, damage: damage)
            let targets = view.targets
            full.draw(view)
            try require(memcmp(pixels, reference, canvas.context.bytesPerRow * canvas.context.height) == 0,
                        "Draft redraw diverged from full repaint")
            try require(targets == view.targets, "Draft redraw changed hit geometry")
        }
        for index in 0..<20 {
            let point = try center(.plan(.resize(index.isMultiple(of: 2) ? 5 : -5)))
            try compare(view.mouseDown(point))
            try compare(view.mouseUp(point))
        }
        // A drag to another control must not commit a resize.
        let prior = view.shadow?.scene.rows
        view.mouseDown(try center(.plan(.resize(5))))
        let damage = view.mouseUp(try center(.plan(.resize(-5))))
        try require(damage == nil && prior == view.shadow?.scene.rows, "Applied mismatched pointer gesture")
    }

    private func largeInventory() throws {
        var evidence = InventoryFixture.evidence()
        for i in 0..<21 {
            let pid = Int32(1000 + i)
            let app = ObservedApplication(
                process: ProcessIdentity(pid: pid, birth: UInt64(901 + i)),
                name: String(repeating: "Architecture ⋄ 画面 ∙ ", count: 7) + "\(i)",
                access: .unavailable)
            evidence.applications.append(app)
            evidence.server.append(ServerWindow(
                number: UInt32(401 + i), pid: app.id.pid, frame: PointRect(20 + i, 30 + i, 940, 647),
                onScreen: true))
        }
        for i in 1...9 {
            let frame = PointRect(1600 * i, -300, 1600, 1000)
            evidence.displays.append(DisplayEvidence(attachment: UInt64(i) + 200, number: UInt32(i) + 4,
                                                      frame: frame, usable: frame, builtIn: false, main: false,
                                                      scale: 1, notch: 0))
        }
        var inventory = InventoryReducer(session: SessionID("pager"))
        inventory.commit(evidence, stamp: Stamp(epoch: 1, sequence: 1), at: evidence.sampledAt)
        canvas.draw(view)
        try click(.open(.source))
        try click(.mode(.native))
        view.receive(DesktopObservation(inventory: inventory.snapshot, metrics: [], now: evidence.sampledAt))
        canvas.draw(view)
        guard let model = view.shadow else { throw PreviewError("Missing owner model") }
        var all = Set<WindowID>()
        for page in 0..<4 {
            try invariant()
            for target in view.targets {
                if case .plan(.toggle(let id)) = target.action { all.insert(id) }
            }
            if page < 3 { try click(.inventoryPage(1)) }
        }
        try require(all == Set(inventory.snapshot.windows.map(\.id)) && all.count == 26, "Unreachable inventory row")
        try click(.candidates)
        try invariant()
        try require(!view.targets.contains { $0.action == .inventoryPage(-1) }, "Filter kept a stale inventory page")
        let ready = Set(inventory.snapshot.windows.filter(\.eligible).map(\.id))
        var filtered = Set<WindowID>()
        for page in 0..<4 {
            for target in view.targets {
                if case .plan(.toggle(let id)) = target.action { filtered.insert(id) }
            }
            if page < 3 { try click(.inventoryPage(1)) }
        }
        try require(filtered == ready && filtered.count < all.count, "Candidate filter lost identities or admitted a refusal")
        try click(.candidates)
        for _ in 0..<3 { try click(.inventoryPage(1)) }
        try click(.open(.inventory))
        try click(.page(1))
        try invariant()
        try require(view.row == 1, "Missing display page")
        try press(.escape)
        try press(.up)
        try invariant()
        let page = view.targets.compactMap { target -> WindowID? in
            if case .plan(.toggle(let id)) = target.action { return id }
            return nil
        }
        try require(page.count == 7, "Missing long-name window")
        for id in page { try click(.plan(.toggle(id))) }
        try click(.inventoryPage(1))
        let next = view.targets.compactMap { target -> WindowID? in
            if case .plan(.toggle(let id)) = target.action { return id }
            return nil
        }
        try require(next.count >= 2, "Missing final inventory rows")
        try click(.plan(.toggle(next[0])))
        let eight = model.scene.selected
        try click(.plan(.toggle(next[1])))
        try require(eight.count == 8 && model.scene.selected == eight && model.scene.phase == .withheld
                    && model.scene.reason.contains("Limit of 8"), "Selection exceeded the draft bound")
        try click(.inventoryPage(-1))
        try click(.framesPage(1))
        try click(.framesPage(1))
        try click(.plan(.select(page[6])))
        try require(model.scene.anchor == page[6], "Paged anchor selection used a row index as an identity")
        try click(.open(.observedWindow(page[6])))
        try invariant()
        try press(.escape)
        let held = try center(.plan(.toggle(page[6])))
        view.mouseDown(held)
        inventory.gap()
        view.receive(DesktopObservation(inventory: inventory.snapshot, metrics: [], now: evidence.sampledAt))
        canvas.draw(view)
        view.mouseUp(held)
        try require(model.scene.selected.isEmpty && model.scene.phase == .invalidated, "Gap retained draft or press")
        try click(.candidates)
        try require(!view.targets.contains { if case .plan(.toggle) = $0.action { true } else { false } },
                    "Gap left selectable candidates")
        try click(.candidates)
        try invariant()
    }

    private func inputOrdinals() throws {
        view.send(.scenario(.sandbox))
        for _ in 1...10 { view.send(.next) }
        try require(scene.tick == 10 && scene.inputs.attempted == 0, "Idle turns invented input")
        canvas.draw(view)
        try click(.dispatch(.run(.select(4))))
        try press(.input)
        try require(scene.inputs.withheld == 1 && scene.inputs.delivered == 0, "Empty slot accepted input")
        try click(.dispatch(.run(.select(9))))
        try click(.dispatch(.run(.pick(2))))
        try press(.input)
        try require(scene.inputs.superseded == 1, "Owner intent failed to supersede an obsolete receiver")
        try click(.dispatch(.run(.pick(1))))
        try click(.dispatch(.run(.close)))
        try press(.input)
        try require(scene.inputs.withheld == 2 && scene.inputs.delivered == 0, "Closed editor accepted input")
        view.send(.scenario(.workflow))
        for _ in 1...26 { view.send(.next) }
        try require(scene.tick == 26 && scene.inputs.delivered == 4 && scene.inputs.attempted == 4,
                    "Workflow turns inflated editor input")
        for mode in [Scenario.success, .revocation] {
            view.send(.scenario(mode))
            for _ in 1...120 { view.send(.next) }
            try require(scene.inputs.attempted == 120 && scene.inputs.delivered == 120, "Standard replay lost input")
        }
    }

    private func fencesAndWorkflow() throws {
        view.send(.scenario(.revocation))
        for _ in 1...25 { view.send(.next) }
        canvas.draw(view)
        try click(.open(.agent))
        // Once a resize is queued the inspector offers cancellation, never a
        // second conflicting arrangement. Keep that press across revocation.
        try require(view.inspection?.latestStatus == "queued", "Expected a scoped queued receipt")
        let held = try center(.dispatch(.run(.agentCancel)))
        view.mouseDown(held)
        view.send(.next)
        canvas.draw(view)
        let fenced = scene
        view.mouseUp(held)
        let stale: [Action] = [.dispatch(.run(.agentArrange)), .dispatch(.run(.agentFault)),
                               .dispatch(.run(.agentFocus)), .dispatch(.run(.agentDelay)),
                               .dispatch(.run(.agentFinish)), .dispatch(.run(.agentCancel)),
                               .dispatch(.run(.agentEdit)), .dispatch(.run(.revoke)), .dispatch(.run(.allocate))]
        try require(scene == fenced && !scene.lease.active && scene.lease.widget == nil && scene.lease.outstanding == 0
                    && view.inspection == nil && scene.lease.quarantined == 1 && !view.targets.contains { stale.contains($0.action) },
                    "Stale agent controls remained after the playback fence")
        try press(.escape)
        try press(.commands)
        try press(.text("agent.finish"))
        try require(view.items.count == 1 && view.items.first?.warning != nil &&
                    !view.targets.contains { $0.action == .dispatch(.invoke("agent.finish")) },
                    "Palette retained an enabled action for a fenced layout")
        try press(.enter)
        try require(scene == fenced && view.panel == .palette, "Return invoked a stale grant")
        try press(.escape)
        for _ in 27...120 { view.send(.next) }
        canvas.draw(view)
        try click(.dispatch(.run(.allocate)))
        try require(scene.lease.active && scene.length == 220 && scene.tick == 120
                    && scene.inputs.delivered == 120 && scene.events.contains(where: { $0.status == .unknown }),
                    "New work reset the clock or erased an unknown receipt")
        try click(.open(.agent))
        try click(.dispatch(.run(.agentArrange)))
        try require(scene.events.first?.status == .verified, "New work failed after scripted recovery")

        view.send(.scenario(.sandbox))
        view.send(.run(.allocate))
        for _ in 1...99 { view.send(.next) }
        canvas.draw(view)
        try click(.dispatch(.run(.switchBank)))
        let primary = scene.displays[0]
        try click(.dispatch(.next))
        let destinations = view.targets.compactMap { target -> Int? in
            if case .dispatch(.run(.select(let n))) = target.action { n } else { nil }
        }
        try require(primary.slot == 14 && scene.displays[0] == primary && scene.displays[1].slot == nil
                    && scene.displays[1].windows.isEmpty && destinations == Array(11...20),
                    "Standby invented an active bank or moved the owner at expiry")
        try click(.dispatch(.run(.switchBank)))
        try require(scene.displays[0].slot == 9 && scene.displays[1].slot == 14, "Explicit bank return lost a slot")

        view.send(.scenario(.workflow))
        for _ in 1...7 { view.send(.next) }
        guard let files = scene.displays.lazy.flatMap(\.windows).first(where: { $0.app == .yazi })?.tab else {
            throw PreviewError("Missing Yazi tab in the presentation")
        }
        try require(files.loaded && files.hover == SimulatedYazi.item && files.selection == ["README.md"],
                    "Presentation confused Yazi selection with hover")
        for _ in 8...26 { view.send(.next) }
        try require(scene.inputs.delivered == 4 && scene.task.contains("detached") && scene.selectedSlot == 14,
                    "Late launch stole attention or terminal visibility implied task completion")
    }

    private func timingAccounting() throws {
        let timing = FrameTiming()
        for n in 0...520 as ClosedRange<UInt64> {
            let t = 100_000 + n * 1_000
            timing.committed(timestamp: 0, received: t, at: t + 1)
            timing.committed(timestamp: 0, received: t + 7, at: t + 9)
            timing.drew(start: t + 12, end: t + 18)
            timing.submitted(at: t + 20)
        }
        let summary = timing.summary
        try require(summary.contains("Coalesced 521") && summary.contains("n=521 13/13/13/13"),
                    "Input coalescing distorted reported AppKit intervals")
    }
}

private final class SampleFeed: ShadowFeed {
    private let deliver: @MainActor (DesktopObservation) -> Void
    private let value = InventoryFixture.desktop()
    private(set) var demand = Set<RailModule>()
    private(set) var starts = 0
    private(set) var stops = 0
    private(set) var refreshes = 0
    var now: Tick

    init(_ deliver: @escaping @MainActor (DesktopObservation) -> Void) {
        self.deliver = deliver
        now = value.now
    }

    func setDemand(_ modules: Set<RailModule>) { demand = modules }
    func start() { starts += 1; deliver(value) }
    func refresh() { refreshes += 1; deliver(value) }
    func stop() { stops += 1 }
    func sendAfterStop() { deliver(value) }
}

extension Checks {
    @MainActor
    func observationLifecycle() throws {
        var feeds = [SampleFeed]()
        var calls = 0, fullDraws = 0
        let link = ObservationLink(view: view, open: { callback in
            let sample = SampleFeed(callback)
            feeds.append(sample)
            return sample
        }, changed: { all in
            calls += 1
            if all { fullDraws += 1 }
        })
        func act(_ action: Action) throws {
            try click(action)
            link.synchronize()
            canvas.draw(view)
        }
        canvas.draw(view)
        link.synchronize()
        try act(.open(.source))
        try act(.mode(.fixture))
        try require(feeds.isEmpty, "Simulator or synthetic source initiated observation")
        try act(.open(.source))
        try act(.mode(.native))
        guard let reader = feeds.first, let draft = view.shadow, let seed = draft.scene.snapshot,
              let first = seed.windows.first(where: \.eligible), let second = seed.windows.last(where: \.eligible)
        else { throw PreviewError("Missing injected observer") }
        try require(reader.starts == 1 && reader.demand.count < 11 && reader.stops == 0, "Duplicate or excessive demand")
        try act(.open(.readings))
        try require(reader.demand == Set(RailModule.allCases), "Readings did not share all providers")
        try press(.escape)
        link.synchronize()
        try require(reader.demand.count < 11, "Hidden provider panel kept unnecessary demand")
        try act(.refresh)
        try require(reader.refreshes == 1 && feeds.count == 1 && fullDraws == 1,
                    "Identical refresh restarted the observer or forced a full redraw")
        try act(.plan(.toggle(first.id)))
        try act(.plan(.toggle(second.id)))
        try act(.plan(.split(.right)))
        let held = try center(.plan(.resize(5)))
        view.mouseDown(held)
        reader.now = seed.sampledAt + seed.ttl
        try require(link.age(), "Source age did not hit an exact TTL")
        canvas.draw(view)
        view.mouseUp(held)
        try require(draft.scene.phase == .invalidated && draft.scene.selected.isEmpty && draft.scene.rows.isEmpty
                    && view.pressed == nil, "Stale proposal or gesture survived expiry")
        try act(.refresh)
        try require(draft.scene.snapshot?.coherent == false, "Old callback resurrected a stale inventory")
        view.setVisibility(false)
        link.synchronize()
        let prior = calls
        reader.sendAfterStop()
        try require(view.shadow?.scene.snapshot == nil && reader.stops == 1 && calls == prior,
                    "Hidden preview retained a native observation")
        view.setVisibility(true)
        link.synchronize()
        try require(view.needsRestart && feeds.count == 1, "Restoration opted into observation without the owner")
        canvas.draw(view)
        try act(.refresh)
        try require(feeds.count == 2 && !view.needsRestart && feeds[1].starts == 1, "Explicit restart was lost")
        let restarted = calls
        reader.sendAfterStop()
        try require(calls == restarted, "Late sample reached the replacement enrollment")
        try act(.mode(nil))
        try require(view.shadow == nil && feeds[1].stops == 1 && !view.needsClock,
                    "Returning to simulator left a feed or worker active")
        link.stop()
        try require(feeds[1].stops == 1, "Stop was not idempotent")
    }
}
