import DesktopCore

package enum Node: Equatable, Sendable {
    case leaf(ManagedWindow)
    case branch(Axis, Fraction, Int, Int)
}

struct ResolvedCut: Equatable, Sendable {
    let span, size: Int
}

struct RestorePoint: Equatable, Sendable {
    let sibling: Int
    let axis: Axis
    let share: Fraction
    let low: Bool
    var resolved: ResolvedCut?
}

struct Floating: Equatable, Sendable {
    let window: ManagedWindow
    // Preserve the unclipped baseline. Repeated scale changes must not
    // accumulate rounding or permanent shrinkage on a smaller attachment.
    let original: PixelRect
    let origin: Panel
    var restore: RestorePoint?
}

// Flat storage makes both traversal and destruction independent of tree depth.
// Nodes are never recycled, including while a float has a dormant anchor.
package struct WorkspaceTree: Equatable, Sendable {
    package let space: Space
    package internal(set) var version: UInt64
    package internal(set) var root: Int?
    package internal(set) var nodes: [Int: Node]
    package internal(set) var history: [WindowID]
    package internal(set) var mask: Mask?
    private var next: Int
    private var minima: [Int: Minimum] = [:]
    // Keep the resolved cut when minima relax after a local edit. A resize
    // or changed span reconsiders the original manual fraction.
    private var clamps: [Int: ResolvedCut] = [:]
    private var parent: [Int: Int] = [:]
    private var index: [WindowID: Int] = [:]
    package private(set) var leaves: [ManagedWindow] = []
    package private(set) var bounds: [WindowID: PixelRect] = [:]
    package private(set) var members: Set<ManagedWindow> = []
    private(set) var floats: [WindowID: Floating] = [:]
    private(set) var lastPanel: Panel?
    // The first eligible instance is a fallback until a genuine selection.
    // Keep its identity through reordering without inventing a focus event.
    private var fallback: WindowID?
    package var selected: WindowID? { mask?.target ?? history.first ?? fallback }
    package var floating: [ManagedWindow] {
        floats.values.map(\.window).sorted { $0.id.generation < $1.id.generation }
    }
    package func isFloating(_ id: WindowID) -> Bool { floats[id] != nil }
    package func window(_ id: WindowID) -> ManagedWindow? {
        if let k = index[id], case .leaf(let w) = nodes[k] { return w }
        return floats[id]?.window
    }

    // Seed data is checked once by LayoutState, then all edits preserve the indexes.
    package init(
        space: Space, version: UInt64 = 1, root: Int? = nil, nodes: [Int: Node] = [:], history: [WindowID] = []
    ) {
        self.space = space
        self.version = version
        self.root = root
        self.nodes = nodes
        self.history = history
        self.next = nodes.keys.max() ?? 0
    }

    mutating func validate(_ v: LayoutVersion, policy: LayoutPolicy) throws(PlanError) {
        // A runtime tree carries derived caches and may include floats from
        // a previous epoch. Cold construction accepts structural seeds only.
        guard members.isEmpty, lastPanel == nil, floats.isEmpty, mask == nil,
            version > 0, nodes.count < 32_768, (root == nil) == nodes.isEmpty, history.count <= 2
        else { throw .refused(.invalidTree) }
        if let root {
            var stack = [root]
            var order: [Int] = []
            var seen = Set<Int>()
            while let key = stack.popLast() {
                guard key > 0, seen.insert(key).inserted, let node = nodes[key] else {
                    throw .refused(.invalidTree)
                }
                order.append(key)
                switch node {
                case .leaf(let w):
                    try w.validate(v)
                    guard index.updateValue(key, forKey: w.id) == nil else { throw .refused(.duplicateIdentity) }
                    members.insert(w)
                case .branch(_, let fraction, let a, let b):
                    guard fraction.valid else { throw .refused(.invalidTree) }
                    parent[a] = key
                    parent[b] = key
                    stack.append(b)
                    stack.append(a)
                }
            }
            guard seen.count == nodes.count else { throw .refused(.invalidTree) }
            for key in order.reversed() { try updateMinimum(key, gap: policy.gap) }
        }
        guard Set(history).count == history.count, history.allSatisfy({ index[$0] != nil }) else {
            throw .refused(.staleIdentity)
        }
    }

    private mutating func updateMinimum(_ key: Int, gap: Int) throws(PlanError) {
        switch nodes[key] {
        case .leaf(let w): minima[key] = w.minimum
        case .branch(let axis, _, let a, let b):
            guard let first = minima[a], let second = minima[b] else { throw .refused(.invalidTree) }
            minima[key] = try first.joined(with: second, on: axis, gap: gap)
        case nil: throw .refused(.invalidTree)
        }
    }

    private mutating func repair(from node: Int?, gap: Int) throws(PlanError) {
        var cursor = node
        while let key = cursor {
            let old = minima[key]
            try updateMinimum(key, gap: gap)
            if old == minima[key] { break }
            cursor = parent[key]
        }
    }

    mutating func layout(on panel: Panel?, policy: LayoutPolicy) throws(PlanError) -> Bool {
        defer {
            if history.isEmpty && fallback == nil { fallback = leaves.first?.id ?? floating.first?.id }
        }
        // Suspended workspaces keep their last verified base geometry privately.
        guard let panel else {
            if lastPanel == nil {
                var work = root.map { [$0] } ?? []
                while let key = work.popLast() {
                    switch nodes[key] {
                    case .leaf(let w): leaves.append(w)
                    case .branch(_, _, let a, let b): work.append(b); work.append(a)
                    case nil: throw .refused(.invalidTree)
                    }
                }
            }
            return false
        }
        // partition checks each pin against its own axis span. Translating
        // the canvas cannot invalidate an otherwise identical split.
        lastPanel = panel
        let canvas = try panel.usable.inset(policy.inset)
        leaves = []
        bounds = [:]
        bounds.reserveCapacity(index.count)
        var clamped = false
        if let root {
            guard let min = minima[root], canvas.fits(min) else { throw .refused(.infeasible) }
            let result = try partition(root, canvas, policy)
            leaves = result.leaves
            clamped = result.clamped
        }
        for (id, f) in floats {
            bounds[id] = try f.original.translated(from: f.origin, to: panel, minimum: f.window.minimum)
        }
        return clamped
    }

    private mutating func partition(_ start: Int, _ area: PixelRect, _ policy: LayoutPolicy)
        throws(PlanError) -> (leaves: [ManagedWindow], clamped: Bool)
    {
        var ordered: [ManagedWindow] = []
        if start == root { ordered.reserveCapacity(index.count) }
        var stack = [(start, area)]
        var clamped = false
        while let (key, frame) = stack.popLast() {
            switch nodes[key] {
            case .leaf(let w):
                ordered.append(w)
                bounds[w.id] = frame
            case .branch(let axis, let ratio, let lo, let hi):
                guard let a = minima[lo], let b = minima[hi] else { throw .refused(.invalidTree) }
                let span = axis == .horizontal ? frame.width : frame.height
                let pin = clamps[key].flatMap { $0.span == span ? $0.size : nil }
                let result = try frame.split(axis, ratio, policy.gap, a, b, pinned: pin)
                if result.clamped {
                    clamped = true
                    clamps[key] = ResolvedCut(span: span, size: axis == .horizontal ? result.0.width : result.0.height)
                } else if pin != nil {
                    clamps[key] = nil
                }
                stack.append((hi, result.1))
                stack.append((lo, result.0))
            case nil: throw .refused(.invalidTree)
            }
        }
        return (ordered, clamped)
    }

    private mutating func store(_ node: Node) throws(PlanError) -> Int {
        guard next < Int.max else { throw .refused(.capacity) }
        next += 1
        nodes[next] = node
        return next
    }

    private mutating func replace(_ key: Int, by replacement: Int) throws(PlanError) {
        if let p = parent[key] {
            guard case .branch(let axis, let share, let a, let b) = nodes[p], a == key || b == key else {
                throw .refused(.invalidTree)
            }
            nodes[p] = .branch(axis, share, a == key ? replacement : a, b == key ? replacement : b)
            parent[replacement] = p
        } else {
            guard root == key else { throw .refused(.invalidTree) }
            root = replacement
            parent[replacement] = nil
        }
        parent[key] = nil
    }

    mutating func attach(_ w: ManagedWindow, at point: RestorePoint?, policy: LayoutPolicy) throws(PlanError) {
        let leaf = try store(.leaf(w))
        index[w.id] = leaf
        minima[leaf] = w.minimum
        members.insert(w)
        if let point {
            let key = point.sibling
            let branch = try store(.branch(point.axis, point.share, point.low ? leaf : key, point.low ? key : leaf))
            try replace(key, by: branch)
            parent[leaf] = branch
            parent[key] = branch
            if let resolved = point.resolved { clamps[branch] = resolved }
            try repair(from: branch, gap: policy.gap)
        } else {
            guard root == nil else { throw .refused(.invalidTree) }
            root = leaf
        }
    }

    private mutating func detachTile(_ w: ManagedWindow, policy: LayoutPolicy) throws(PlanError) -> RestorePoint? {
        guard let key = index.removeValue(forKey: w.id) else { throw .refused(.staleIdentity) }
        nodes[key] = nil
        minima[key] = nil
        guard let p = parent.removeValue(forKey: key) else {
            root = nil
            return nil
        }
        guard case .branch(let axis, let share, let a, let b) = nodes[p] else { throw .refused(.invalidTree) }
        let sibling = a == key ? b : a
        try replace(p, by: sibling)
        nodes[p] = nil
        minima[p] = nil
        let resolved = clamps.removeValue(forKey: p)
        try repair(from: parent[sibling], gap: policy.gap)
        return RestorePoint(sibling: sibling, axis: axis, share: share, low: a == key, resolved: resolved)
    }

    mutating func remove(_ w: ManagedWindow, policy: LayoutPolicy) throws(PlanError) -> Floating? {
        let float = floats.removeValue(forKey: w.id)
        if float == nil { _ = try detachTile(w, policy: policy) }
        history.removeAll { $0 == w.id }
        if fallback == w.id { fallback = nil }
        if mask?.target == w.id { mask = nil }
        members.remove(w)
        return float
    }

    mutating func addFloat(_ f: Floating) {
        members.insert(f.window)
        floats[f.window.id] = f
    }

    mutating func toggleFloat(_ w: ManagedWindow, policy: LayoutPolicy) throws(PlanError) -> Bool {
        if let f = floats.removeValue(forKey: w.id) {
            if let point = f.restore, nodes[point.sibling] != nil {
                try attach(w, at: point, policy: policy)
                return false
            }
            let anchor = history.compactMap { index[$0] }.first ?? leaves.first.flatMap { index[$0.id] }
            let point = anchor.map { key in
                var side = Side.right
                if case .leaf(let tile) = nodes[key], let frame = bounds[tile.id] { side = frame.longSide }
                return RestorePoint(sibling: key, axis: side.axis, share: policy.share, low: side.low)
            }
            try attach(w, at: point, policy: policy)
            return f.restore != nil || point != nil
        }
        guard let frame = bounds[w.id], let panel = lastPanel else { throw .needsEvidence(.geometry) }
        let point = try detachTile(w, policy: policy)
        addFloat(Floating(window: w, original: frame, origin: panel, restore: point))
        return false
    }

    package func parentShare(of id: WindowID) -> (share: Fraction, low: Bool)? {
        guard let key = index[id], let p = parent[key], case .branch(_, let share, let a, _) = nodes[p]
        else { return nil }
        return (share, key == a)
    }

    // The first and last leaves supply the outside corners of any BSP
    // subtree. A ratio edit changes neither its outside frame nor membership.
    private func corner(_ start: Int, high: Bool) -> PixelRect? {
        var key = start
        while case .branch(_, _, let a, let b) = nodes[key] { key = high ? b : a }
        guard case .leaf(let w) = nodes[key] else { return nil }
        return bounds[w.id]
    }

    mutating func resize(_ w: ManagedWindow, to share: Fraction, policy: LayoutPolicy)
        throws(PlanError) -> (leaves: [ManagedWindow], clamped: Bool)
    {
        guard share.valid else { throw .refused(.infeasible) }
        guard let key = index[w.id], let p = parent[key], case .branch(let axis, _, let a, let b) = nodes[p]
        else { throw .refused(.boundary) }
        guard let lo = corner(a, high: false), let hi = corner(b, high: true) else {
            throw .needsEvidence(.geometry)
        }
        let box = PixelRect(lo.x, lo.y, hi.x + hi.width - lo.x, hi.y + hi.height - lo.y)
        nodes[p] = .branch(axis, share, a, b)
        clamps[p] = nil
        return try partition(p, box, policy)
    }

    mutating func select(_ id: WindowID) {
        fallback = nil
        history = [id] + history.filter { $0 != id }.prefix(1)
    }
}

extension WorkspaceTree {
    func resolveAnchor(_ placement: Placement, notes: inout [PlanNote]) throws(PlanError) -> Int? {
        if let id = placement.anchor, let key = index[id] { return key }
        if placement.required { throw .refused(.staleAnchor) }
        if placement.anchor != nil { notes.append(.staleHint) }
        return nil
    }

    // A sampled pointer is advice. It cannot cross display generations.
    private func fresh(_ sample: PointerSample?, at tick: UInt64, policy: LayoutPolicy) -> PointerSample? {
        guard let sample, sample.display == lastPanel?.id, sample.at <= tick, tick - sample.at <= policy.pointerTTL,
              (-PixelRect.limit...PixelRect.limit).contains(sample.x),
              (-PixelRect.limit...PixelRect.limit).contains(sample.y) else { return nil }
        return sample
    }

    // A launch can outlive a pointer sample. Resolve the side at the
    // gesture, conditional on this exact leaf still having these bounds.
    package func launchSplit(_ id: WindowID, pointer: PointerSample?, at tick: UInt64,
                             policy: LayoutPolicy) -> (frame: PixelRect, side: Side)? {
        guard let frame = bounds[id], let point = fresh(pointer, at: tick, policy: policy) else { return nil }
        return (frame, frame.side(at: point))
    }

    mutating func insert(
        _ w: ManagedWindow, using p: Placement, cut: LayoutObservation, policy: LayoutPolicy,
        notes: inout [PlanNote]
    ) throws(PlanError) -> Side? {
        let pointer = fresh(p.pointer, at: cut.tick, policy: policy)
        var key = try resolveAnchor(p, notes: &notes)
        guard root != nil else {
            try attach(w, at: nil, policy: policy)
            return nil
        }
        if key == nil {
            key = cut.history.prefix(2).compactMap { index[$0] }.first
                ?? history.compactMap { index[$0] }.first
                ?? cut.focused.flatMap { index[$0] }
        }
        if key == nil, let pointer {
            var best = Int.max
            for tile in leaves {
                guard let frame = bounds[tile.id] else { throw .needsEvidence(.geometry) }
                if frame.contains(pointer) {
                    key = index[tile.id]
                    break
                }
                let distance = frame.distance(x2: pointer.x * 2, y2: pointer.y * 2)
                if distance < best {
                    best = distance
                    key = index[tile.id]
                }
            }
        }
        if key == nil, let first = leaves.first { key = index[first.id] }
        guard let key, case .leaf(let tile) = nodes[key], let frame = bounds[tile.id] else {
            throw .needsEvidence(.geometry)
        }
        let side: Side
        if let direction = p.direction { side = direction }
        else if let pointer { side = frame.side(at: pointer) }
        else { side = frame.longSide; notes.append(.noPointer) }

        // Never borrow pixels from an unrelated branch to force an insertion.
        let needed = try tile.minimum.joined(with: w.minimum, on: side.axis, gap: policy.gap)
        guard frame.fits(needed) else { throw .refused(.infeasible) }
        let point = RestorePoint(sibling: key, axis: side.axis, share: policy.share, low: side.low)
        try attach(w, at: point, policy: policy)
        return side
    }

    private func neighbor(of w: ManagedWindow, toward side: Side) throws(PlanError) -> ManagedWindow {
        guard var branch = index[w.id], let frame = bounds[w.id] else { throw .refused(.boundary) }
        var stack: [Int] = []
        while let p = parent[branch], case .branch(let axis, _, let lo, let hi) = nodes[p] {
            if axis == side.axis && (side.low ? branch == hi : branch == lo) {
                stack.append(side.low ? lo : hi)
                break
            }
            branch = p
        }
        var best: ManagedWindow?
        var overlap = -1
        var distance = Int.max
        while let k = stack.popLast() {
            switch nodes[k] {
            case .branch(let axis, _, let lo, let hi):
                if axis == side.axis { stack.append(side.low ? hi : lo) }
                else { stack.append(hi); stack.append(lo) }
            case .leaf(let tile):
                guard let candidate = bounds[tile.id] else { throw .needsEvidence(.geometry) }
                let horizontal = side.axis == .horizontal
                let end = horizontal
                    ? min(frame.y + frame.height, candidate.y + candidate.height)
                    : min(frame.x + frame.width, candidate.x + candidate.width)
                let start = horizontal ? max(frame.y, candidate.y) : max(frame.x, candidate.x)
                let common = max(0, end - start)
                let d = candidate.distance(x2: frame.x * 2 + frame.width, y2: frame.y * 2 + frame.height)
                if common > overlap || (common == overlap && d < distance) {
                    best = tile
                    distance = d
                    overlap = common
                }
            case nil: throw .refused(.invalidTree)
            }
        }
        guard let best else { throw .refused(.boundary) }
        return best
    }

    /// Leave the old place, which closes, then split the tile that was next to it.
    private mutating func relocate(_ w: ManagedWindow, toward side: Side, beside other: ManagedWindow, policy: LayoutPolicy)
        throws(PlanError)
    {
        guard let old = bounds[w.id] else { throw .needsEvidence(.geometry) }
        _ = try detachTile(w, policy: policy)
        _ = try layout(on: lastPanel, policy: policy)
        guard let key = index[other.id], let frame = bounds[other.id] else { throw .needsEvidence(.geometry) }
        let axis = frame.longSide.axis
        let low: Bool
        if axis != side.axis {
            // Stay level with the old place.
            low = axis == .horizontal ? 2 * old.x + old.width < 2 * frame.x + frame.width
                                      : 2 * old.y + old.height < 2 * frame.y + frame.height
        } else {
            // Enter at the near edge. A tile that grew over the old place is passed instead.
            let outside = switch side {
            case .right: old.x + old.width <= frame.x
            case .left: frame.x + frame.width <= old.x
            case .down: old.y + old.height <= frame.y
            case .up: frame.y + frame.height <= old.y
            }
            low = side.low != outside
        }
        guard frame.fits(try other.minimum.joined(with: w.minimum, on: axis, gap: policy.gap)) else { throw .refused(.infeasible) }
        try attach(w, at: RestorePoint(sibling: key, axis: axis, share: policy.share, low: low), policy: policy)
        _ = try layout(on: lastPanel, policy: policy)
    }

    /// Nothing is on that side: turn the split this window shares, so it gets the half it moves toward.
    private mutating func turn(_ w: ManagedWindow, toward side: Side, policy: LayoutPolicy) throws(PlanError) {
        guard let key = index[w.id], let p = parent[key], case .branch(let axis, _, let a, let b) = nodes[p],
              axis != side.axis else { throw .refused(.boundary) }
        let other = a == key ? b : a
        nodes[p] = .branch(side.axis, policy.share, side.low ? key : other, side.low ? other : key)
        clamps[p] = nil
        try repair(from: p, gap: policy.gap)
        _ = try layout(on: lastPanel, policy: policy)
    }

    /// The tiles that changed, or nil when the whole workspace was laid out again.
    mutating func directional(_ w: ManagedWindow, _ side: Side, move: Bool, policy: LayoutPolicy)
        throws(PlanError) -> [ManagedWindow]?
    {
        guard mask == nil else { throw .refused(.masked) }
        let other: ManagedWindow
        do { other = try neighbor(of: w, toward: side) } catch .refused(.boundary) where move {
            var next = self
            try next.turn(w, toward: side, policy: policy)
            self = next
            return nil
        }
        if move {
            // Two halves of one split trade places. So do tiles too small to split.
            if let a = index[w.id], let b = index[other.id], parent[a] != parent[b] {
                var next = self
                do {
                    try next.relocate(w, toward: side, beside: other, policy: policy)
                    self = next
                    return nil
                } catch .refused(.infeasible) {}
            }
            guard let a = index[w.id], let b = index[other.id],
                let first = bounds[w.id], let second = bounds[other.id],
                first.fits(other.minimum), second.fits(w.minimum),
                let wa = leaves.firstIndex(of: w), let wb = leaves.firstIndex(of: other)
            else { throw .refused(.infeasible) }
            index[w.id] = b
            index[other.id] = a
            nodes[a] = .leaf(other)
            nodes[b] = .leaf(w)
            try repair(from: a, gap: policy.gap)
            try repair(from: b, gap: policy.gap)
            // Both established rectangles remain feasible. Move identities
            // between them without recomputing or rounding unrelated cuts.
            leaves.swapAt(wa, wb)
            bounds[w.id] = second
            bounds[other.id] = first
            return [w, other]
        }
        select(other.id)
        return []
    }
}
