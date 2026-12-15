import Foundation
import WindowInventory

// App-level binding only. All planner inputs, hit tests and drawings use
// detached values and are reproducible with this interface entirely absent.
@MainActor
package protocol ShadowFeed: AnyObject {
    var now: UInt64 { get }
    func start()
    func setDemand(_ modules: Set<RailModule>)
    func refresh()
    func stop()
}

package typealias OpenFeed = @MainActor (@escaping @MainActor (DesktopObservation) -> Void) -> any ShadowFeed

// This is also exercised with a fake feed, without NSApplication. A callback
// belongs to one selection, including re-selecting native mode from native
// mode. Stop fences callbacks before releasing the supporting objects.
@MainActor
package final class ObservationLink {
    private let view: Preview
    private let open: OpenFeed
    private var observer: (any ShadowFeed)?
    private weak var attached: ShadowModel?
    private var sequence = 0
    private var demand = Set<RailModule>()
    private let changed: @MainActor (_ inventoryChanged: Bool) -> Void

    package init(view: Preview, open: @escaping OpenFeed, changed: @escaping @MainActor (Bool) -> Void) {
        self.view = view
        self.open = open
        self.changed = changed
    }

    package func synchronize() {
        guard view.visible, !view.needsRestart, let shadow = view.shadow, shadow.source == .native else {
            stop()
            return
        }
        if attached !== shadow {
            stop()
            attached = shadow
            sequence = shadow.refreshSequence
            let feed = open { [weak self, weak shadow] result in
                guard let self, let shadow, shadow === self.attached, shadow === self.view.shadow else { return }
                let material = self.view.receive(result)
                let expired = self.age()
                if self.view.needsRestart { self.stop() }
                self.changed(material || expired)
            }
            observer = feed
            demand = visibleModules
            feed.setDemand(demand)
            feed.start()
        } else if demand != visibleModules {
            demand = visibleModules
            observer?.setDemand(demand)
        }
        if sequence != shadow.refreshSequence {
            sequence = shadow.refreshSequence
            observer?.refresh()
        }
    }

    private var visibleModules: Set<RailModule> {
        if view.panel == .readings { return Set(RailModule.allCases) }
        return [.workspaces, .cpu, .memory, .disk, .network, .volume, .clock, .battery]
    }

    package func age() -> Bool {
        guard let observer else { return false }
        return view.age(to: observer.now)
    }

    var nextWake: TimeInterval? {
        guard let observer, let deadline = view.shadow?.nextExpiry else { return nil }
        let now = observer.now
        return deadline <= now ? 0 : Double(deadline - now) / 1e9
    }

    package func stop() {
        attached = nil
        observer?.stop()
        observer = nil
        demand.removeAll(keepingCapacity: true)
    }
}
