import Delegation
import PlatformSimulator
import WindowPlanner

extension SimWindow {
    var target: LeaseWindow { LeaseWindow(id: id.id, birth: id.birth, pid: id.pid) }

    func placement(in scope: LeaseScope) throws -> LeasePlacement {
        guard space == scope.workspace, display?.id == scope.display,
              scope.windows.contains(target), mode != .parked, visibility != .suspended,
              let frame else { throw DesktopFault.scopeMismatch }
        return LeasePlacement(x: frame.x, y: frame.y, width: frame.width, height: frame.height,
                              visible: visibility == .visible, floating: mode == .float)
    }
}

extension Prepared {
    // Called independently at admission and immediately before handoff. Both
    // the semantic operation and every changed neighbor belong to its identity.
    package func intent(in scope: LeaseScope) throws -> LeaseIntent {
        _ = try touched(in: scope)
        var changes: [LeaseWindow: LeaseChange] = [:]
        for edit in command.edits {
            guard let old = edit.before, let new = edit.after, changes[old.target] == nil
            else { throw DesktopFault.scopeMismatch }
            changes[old.target] = try LeaseChange(before: old.placement(in: scope), after: new.placement(in: scope))
        }
        switch plan.intent.edit {
        case .resize(let window, let space, let fraction) where space == scope.workspace:
            return .resize(window.lease, numerator: fraction.numerator, denominator: fraction.denominator,
                           changes: changes)
        case .move(let window, let space, let side) where space == scope.workspace:
            guard let direction = LeaseDirection(rawValue: side.rawValue) else { throw DesktopFault.unsupported }
            return .move(window.lease, direction, changes: changes)
        default: throw DesktopFault.scopeMismatch
        }
    }
}
