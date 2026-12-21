import WindowPlanner

// The ordering domain is one exposed workspace. Native drag, resize,
// hide, minimize and keyboard focus have no geometry policy here.
package struct FloatingPage: Sendable, Equatable {
    package let slot: Int
    package let focus: ManagedWindow
    package let members, floats: Set<ManagedWindow>

    /// The page of the current selection, or of a window about to be focused on either display.
    package init?(_ desk: OwnerDesk, focusing window: ManagedWindow? = nil) {
        guard let focused = window ?? desk.selection, desk.exposed(focused), let home = desk.home(focused),
              let number = Slot.number(home), let tree = desk.layout.trees[home], tree.mask == nil,
              !tree.leaves.isEmpty, !tree.floating.isEmpty else { return nil }
        slot = number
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
