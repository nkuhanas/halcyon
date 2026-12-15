import DesktopCore

// Keep the broker independent of the planner and platform types. The trusted
// bridge derives these from the checked proposal at admission and at issue.
// The scope already fixes the attachment and workspace for every changed row.
package struct LeasePlacement: Equatable, Sendable {
    package let x, y, width, height: Int
    package let visible, floating: Bool

    package init(x: Int, y: Int, width: Int, height: Int, visible: Bool, floating: Bool) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.visible = visible
        self.floating = floating
    }

    fileprivate var valid: Bool {
        width > 0 && height > 0 && !x.addingReportingOverflow(width).overflow
            && !y.addingReportingOverflow(height).overflow
    }
}

package struct LeaseChange: Equatable, Sendable {
    package let before, after: LeasePlacement

    package init(before: LeasePlacement, after: LeasePlacement) {
        self.before = before
        self.after = after
    }
}

package enum LeaseDirection: String, Sendable {
    case left, down, up, right
}

package enum LeaseModelEdit: Equatable, Sendable {
    case increment
    case replace([UInt8])
}

// Exact typed equality avoids digest collisions, serialization and arbitrary
// input ordering. Private model content never becomes part of either receipt.
package struct LeaseIntent: Equatable, Sendable {
    private enum Command: Equatable, Sendable {
        case move(LeaseWindow, LeaseDirection)
        case resize(LeaseWindow, Int, Int)
        case model(LeaseModelEdit)
        case unsupported(LeaseAction)
    }

    private let command: Command
    let changes: [LeaseWindow: LeaseChange]

    package static func move(
        _ window: LeaseWindow, _ side: LeaseDirection, changes: [LeaseWindow: LeaseChange]
    ) -> Self {
        Self(command: .move(window, side), changes: changes)
    }

    package static func resize(
        _ window: LeaseWindow, numerator: Int, denominator: Int, changes: [LeaseWindow: LeaseChange]
    ) -> Self {
        guard 0 < numerator, numerator < denominator else { return .request(.layout) }
        var a = numerator
        var b = denominator
        while b != 0 { (a, b) = (b, a % b) }
        return Self(command: .resize(window, numerator / a, denominator / a), changes: changes)
    }

    package static func editModel(_ edit: LeaseModelEdit) -> Self {
        Self(command: .model(edit), changes: [:])
    }

    // Rejected probes still pass through the same accounting. Supplying
    // only a verb can never authorize an effect, even for a valid action.
    package static func request(_ verb: LeaseAction) -> Self {
        Self(command: .unsupported(verb), changes: [:])
    }

    var action: LeaseAction {
        switch command {
        case .move, .resize: .layout
        case .model: .editModel
        case .unsupported(let action): action
        }
    }

    var modelEdit: LeaseModelEdit? {
        if case .model(let edit) = command { return edit }
        return nil
    }

    func valid(for targets: Set<LeaseWindow>) -> Bool {
        switch command {
        case .unsupported: return false
        case .model(let edit):
            guard targets.count == 1 else { return false }
            if case .replace(let bytes) = edit { return bytes.count <= 1024 }
            return true
        case .move(let anchor, _), .resize(let anchor, _, _):
            guard targets.contains(anchor), changes.count == targets.count else { return false }
            return changes.allSatisfy { target, change in
                targets.contains(target) && change.before.valid && change.after.valid
                    && change.before != change.after
            }
        }
    }
}

// Recovery consumes new observations of the same resource. The monotonic
// source cut measures freshness independently of logical layout revisions.
package enum LeaseEvidence: Sendable {
    case layout(observedAt: Stamp, placement: LeasePlacement)
    case model(observedAt: Stamp, revision: UInt64, replacement: [UInt8]? = nil)

    var stamp: Stamp {
        switch self {
        case .layout(let stamp, _), .model(let stamp, _, _): stamp
        }
    }
}
