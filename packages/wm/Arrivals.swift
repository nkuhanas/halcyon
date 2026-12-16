import DesktopCore
import WindowPlanner

// A launch is an origin-bound opportunity to place one specific fresh
// surface. Its attention right is shorter lived and independently revocable.
package struct LaunchOrigin: Sendable {
    package let home: Int
    package let anchor: WindowID?
    private let pointer: PointerSample?
    private let split: (frame: PixelRect, side: Side)?
    package let revision, navigation, topology, sequence, activation, expires: UInt64
    package init(_ desk: OwnerDesk, sequence: UInt64, pointer: PointerSample?, activation: UInt64,
                 at tick: UInt64, expires: UInt64) {
        home = desk.selected
        anchor = desk.selection?.id
        self.pointer = pointer
        let tree = desk.layout.trees[Slot.id(desk.selected)]
        split = anchor.flatMap { tree?.launchSplit($0, pointer: pointer, at: tick, policy: desk.layout.policy) }
        revision = desk.layout.version.revision
        navigation = desk.layout.version.navigation
        topology = desk.layout.version.topology
        self.sequence = sequence
        self.activation = activation
        self.expires = expires
    }

    package func resolve(on desk: OwnerDesk, tick: UInt64, intent: UInt64, activation: UInt64) throws -> (Placement, Bool) {
        let v = desk.layout.version
        guard v.topology == topology, tick < expires, v.revision >= revision else { throw WMFailure.stale }
        let current = v.navigation == navigation && desk.selected == home && sequence == intent
            && activation == self.activation
        let tree = desk.layout.trees[Slot.id(home)]
        let validAnchor = anchor.flatMap { tree?.window($0)?.id }
        if let validAnchor, let split, tree?.bounds[validAnchor] == split.frame {
            return (Placement(direction: split.side, anchor: validAnchor), current)
        }
        return (Placement(anchor: validAnchor, pointer: pointer), current)
    }
}

package struct LaunchMatch: Sendable {
    package let process, birth: UInt64
    package let origin: LaunchOrigin
    package let previous: Set<UInt64>
    package init(process: UInt64, birth: UInt64, origin: LaunchOrigin, previous: Set<UInt64>) {
        self.process = process
        self.birth = birth
        self.origin = origin
        self.previous = previous
    }

    package func unique(_ candidates: [ManagedWindow], tick: UInt64) throws -> ManagedWindow? {
        guard tick < origin.expires, process != 0, birth != 0 else { throw WMFailure.stale }
        let eligible = candidates.filter { $0.process == process && !previous.contains($0.alias) }
        guard eligible.allSatisfy({ $0.birth == birth }) else { throw WMFailure.identityChanged }
        guard eligible.count <= 1 else { throw WMFailure.ambiguous }
        return eligible.first
    }
}
