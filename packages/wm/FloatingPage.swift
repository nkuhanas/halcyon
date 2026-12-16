import WindowPlanner

// The ordering domain is one exposed workspace. Native drag, resize,
// hide, minimize and keyboard focus have no geometry policy here.
package struct FloatingPage: Sendable, Equatable {
    package let slot: Int
    package let focus: ManagedWindow
    package let members, floats: Set<ManagedWindow>

    package init?(_ desk: OwnerDesk) {
        let home = desk.layout.selected
        guard let tree = desk.layout.trees[home], tree.mask == nil, !tree.leaves.isEmpty,
              !tree.floating.isEmpty, let focused = desk.selection, desk.exposed(focused) else { return nil }
        slot = desk.selected
        focus = focused
        members = tree.members
        floats = Set(tree.floating)
    }

    // Native relative order of floats is already the owner's order. Put
    // the backmost float in front first, then the remaining floats in turn.
    package func ordered(_ rows: [ManagedWindow]) -> Bool {
        rows.prefix(floats.count).allSatisfy { floats.contains($0) }
    }
}
