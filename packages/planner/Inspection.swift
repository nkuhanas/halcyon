extension WorkspaceTree {
    // A flat traversal also handles deliberately skewed test trees.
    package func descriptionForInspector(_ name: (ManagedWindow) -> String) -> String {
        enum Token { case visit(Int), text(String) }
        var stack = root.map { [Token.visit($0)] } ?? []
        var label = root == nil ? "Empty" : ""
        while let token = stack.popLast() {
            switch token {
            case .text(let value): label += value
            case .visit(let key):
                switch nodes[key] {
                case .leaf(let w): label += name(w)
                case .branch(let axis, let share, let low, let high):
                    label += "\(axis == .horizontal ? "H" : "V") \(share.numerator)/\(share.denominator) ("
                    stack.append(contentsOf: [.text(")"), .visit(high), .text(", "), .visit(low)])
                case nil: return "Incomplete tree"
                }
            }
        }
        for w in floating { label += "  float " + name(w) }
        return label
    }
}
