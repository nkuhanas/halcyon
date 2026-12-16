// Reject contradictory snapshots before inferring that any instance disappeared.
extension Reading {
    func checked(_ pending: Pending, now: Tick) -> Self {
        switch self {
        case .value(_, let t), .reported(_, let t, _, _):
            if t < pending.started || t > now { return .conflict(.outOfOrder) }
        default: break
        }
        return self
    }
}

extension Observation {
    func validated(for policy: DesktopPolicy, pending: Pending, now: Tick) -> Self {
        var r = self
        r.version = version.checked(pending, now: now)
        r.displays = displays.checked(pending, now: now)
        r.placement = placement.checked(pending, now: now)
        r.focus = focus.checked(pending, now: now)
        r.windows = windows.checked(pending, now: now)
        guard let v = r.version.value, !v.isEmpty, v.utf8.count <= 128 else {
            if r.version.value != nil { r.version = .conflict(.malformed) }
            r.displays = .failed(.unavailable)
            r.placement = .failed(.unavailable)
            r.focus = .failed(.unavailable)
            r.windows = .failed(.unavailable)
            return r
        }
        if let ds = r.displays.value {
            if ds.isEmpty {
                r.displays = .incomplete(.missingDisplay)
            } else if ds.count > 64 {
                r.displays = .failed(.resourceLimit)
            } else if Set(ds.map(\.token)).count != ds.count {
                r.displays = .conflict(.duplicateIdentity)
            } else if ds.filter(\.main).count != 1
                || ds.contains(where: { $0.width <= 0 || $0.height <= 0 || $0.token == 0 })
            {
                r.displays = .conflict(.inconsistentAssignment)
            }
        }
        if let rows = r.placement.value {
            let names = Set(rows.map(\.space.id))
            if rows.count > 4096 {
                r.placement = .failed(.resourceLimit)
            } else if names.count != rows.count {
                r.placement = .conflict(.duplicateIdentity)
            } else if !policy.owner.isSubset(of: names) {
                r.placement = .incomplete(.missingSlot)
            } else if rows.contains(where: { policy.owner.contains($0.space.id) != ($0.space.kind == .owner) }
            ) {
                r.placement = .conflict(.inconsistentAssignment)
            } else if let ds = r.displays.value {
                let ids = Set(ds.map(\.token))
                let visible = rows.filter(\.visible).map(\.display)
                // A leaf-based report has no row for a visible empty
                // workspace. Only configured assignments may omit it.
                let allRequired: Bool
                if case .reported(_, _, _, .configuredAssignment) = r.placement {
                    allRequired = false
                } else { allRequired = true }
                if !rows.allSatisfy({ ids.contains($0.display) }) || Set(visible).count != visible.count
                    || (allRequired && visible.count != ids.count)
                {
                    r.placement = .conflict(.inconsistentAssignment)
                }
            } else {
                r.placement = .incomplete(.missingDisplay)
            }
        }
        if let rows = r.placement.value {
            let names = Set(rows.map(\.space.id))
            if let counts = r.publishedCounts,
                !r.windows.indirect || !Set(counts.keys).isSubset(of: names)
                    || counts.values.contains(where: { !(0...16_384).contains($0) })
            {
                r.windows = .conflict(.inconsistentAssignment)
                r.publishedCounts = nil
            }
            if let f = r.focus.value, !rows.contains(where: { $0.space.id == f && $0.visible }) {
                r.focus = .conflict(.ambiguousFocus)
            }
            if let ws = r.windows.value {
                if ws.count > 16_384 {
                    r.windows = .failed(.resourceLimit)
                } else if Set(ws.map(\.token)).count != ws.count {
                    r.windows = .conflict(.duplicateIdentity)
                } else if ws.contains(where: {
                    !names.contains($0.space) || $0.process <= 0 || $0.incarnation == 0 || $0.token == 0
                }) {
                    r.windows = .conflict(.unconfirmedWindow)
                }
            }
        } else {
            if r.focus.value != nil && !r.focus.indirect { r.focus = .incomplete(.inconsistentAssignment) }
            if r.windows.value != nil { r.windows = .incomplete(.inconsistentAssignment) }
        }
        return r
    }
}
