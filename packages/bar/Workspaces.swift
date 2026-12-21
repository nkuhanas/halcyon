package struct Bank: Sendable, Equatable {
    package enum Style: String, Codable, Sendable {
        case focused, visible, occupied, empty, unknown, stale
    }
    package struct Slot: Sendable, Equatable {
        package let number: Int
        package let style: Style
        package init(_ number: Int, _ style: Style) {
            self.number = number
            self.style = style
        }
    }
    package let slots: [Slot]
    package let canNavigate: Bool
    package let occupancyFresh: Bool
    package init(slots: [Slot], canNavigate: Bool, occupancyFresh: Bool) {
        self.slots = slots
        self.canNavigate = canNavigate
        self.occupancyFresh = occupancyFresh
    }
    // Only a complete page for this display can expose navigation. Keep the
    // last page of labels on disconnect, with neither occupancy nor click rights.
    package static func page(_ numbers: [Int], selected: Int, visible: [Int], occupied: [Int], fresh: Bool) -> Self {
        guard (1...20).contains(numbers.count), Set(numbers).count == numbers.count,
              numbers.allSatisfy({ (1...20).contains($0) }),
              visible.contains(selected), visible.filter(numbers.contains).count == 1 else { return .unavailable }
        let slots = numbers.map { n -> Slot in
            let style: Style = selected == n ? .focused : visible.contains(n) ? .visible
                : occupied.contains(n) ? .occupied : .empty
            return Slot(n, fresh ? style : .stale)
        }
        return Self(slots: slots, canNavigate: fresh, occupancyFresh: fresh)
    }

    // The ten around the shown workspace, for a display too narrow for the later banks together.
    var ten: Self? {
        guard slots.count > 10 else { return nil }
        let shown = slots.firstIndex { $0.style == .focused || $0.style == .visible } ?? 0
        return Self(slots: Array(slots.dropFirst(shown / 10 * 10).prefix(10)),
                    canNavigate: canNavigate, occupancyFresh: occupancyFresh)
    }

    // This describes the current source of workspace data. A disconnected
    // or expired page never identifies a manager just by process presence.
    package static func source(native: Bool?, usable: Bool) -> String {
        usable && native == true ? "Halcyon WM" : "WM unavailable"
    }

    package static let unavailable = Self(slots: [], canNavigate: false, occupancyFresh: false)
    package var stale: Self {
        Self(slots: slots.map { Slot($0.number, .stale) }, canNavigate: false, occupancyFresh: false)
    }
}
