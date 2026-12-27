// All geometry is in top-left backing pixels. A display supplies its own scale
// and usable origin. Only the boundary between displays needs a transform.
package enum Axis: String, Sendable, Codable {
    case horizontal, vertical
}

package enum Side: String, Sendable, CaseIterable, Codable {
    case left, right, up, down
    var axis: Axis { self == .left || self == .right ? .horizontal : .vertical }
    var low: Bool { self == .left || self == .up }
}

package struct Fraction: Equatable, Sendable {
    package let numerator, denominator: Int
    package init(_ numerator: Int, _ denominator: Int) {
        self.numerator = numerator
        self.denominator = denominator
    }
    package static let half = Fraction(1, 2)
    var valid: Bool { numerator > 0 && numerator < denominator && denominator <= 1_000_000 }
}

package struct Minimum: Equatable, Hashable, Sendable {
    package let width, height: Int
    package init(_ width: Int, _ height: Int) {
        self.width = width
        self.height = height
    }
    var valid: Bool { (1...PixelRect.limit).contains(width) && (1...PixelRect.limit).contains(height) }
    func extent(_ axis: Axis) -> Int { axis == .horizontal ? width : height }
    func joined(with other: Minimum, on axis: Axis, gap: Int) throws(PlanError) -> Minimum {
        let combined = axis == .horizontal
            ? Minimum(width + gap + other.width, max(height, other.height))
            : Minimum(max(width, other.width), height + gap + other.height)
        guard combined.valid else { throw .refused(.infeasible) }
        return combined
    }
}

package struct PixelRect: Equatable, Sendable, Codable {
    // These bounds also keep doubled-center squared distances and rational
    // products representable in a signed 64-bit Int. Check before arithmetic.
    static let limit = 1 << 27
    package let x, y, width, height: Int
    package init(_ x: Int, _ y: Int, _ width: Int, _ height: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
    var valid: Bool {
        (-Self.limit...Self.limit).contains(x) && (-Self.limit...Self.limit).contains(y)
            && Minimum(width, height).valid && x + width <= Self.limit && y + height <= Self.limit
    }
    func fits(_ size: Minimum) -> Bool { width >= size.width && height >= size.height }
    func inset(_ amount: Int) throws(PlanError) -> Self {
        let inner = Self(x + amount, y + amount, width - 2 * amount, height - 2 * amount)
        guard inner.valid else { throw .refused(.infeasible) }
        return inner
    }
    func contains(_ sample: PointerSample) -> Bool {
        sample.x >= x && sample.x < x + width && sample.y >= y && sample.y < y + height
    }
    func distance(x2: Int, y2: Int) -> Int {
        let dx = x * 2 + width - x2
        let dy = y * 2 + height - y2
        return dx * dx + dy * dy
    }
    /// The new half when no pointer chooses one: across the longer side, so repeated splits stay usable.
    var longSide: Side { width >= height ? .right : .down }
    func side(at p: PointerSample) -> Side {
        if longSide == .right { return 2 * (p.x - x) < width ? .left : .right }
        return 2 * (p.y - y) < height ? .up : .down
    }
    func split(_ axis: Axis, _ ratio: Fraction, _ gap: Int, _ a: Minimum, _ b: Minimum, pinned: Int? = nil)
        throws(PlanError) -> (Self, Self, clamped: Bool)
    {
        let horizontal = axis == .horizontal
        let extent = (horizontal ? width : height) - gap
        let proposed = extent * ratio.numerator / ratio.denominator
        let size = max(a.extent(axis), min(pinned ?? proposed, extent - b.extent(axis)))
        let other = extent - size
        guard other >= b.extent(axis) else { throw .refused(.infeasible) }
        let lo = horizontal ? Self(x, y, size, height) : Self(x, y, width, size)
        let hi = horizontal ? Self(x + size + gap, y, other, height) : Self(x, y + size + gap, width, other)
        guard lo.fits(a), hi.fits(b) else { throw .refused(.infeasible) }
        return (lo, hi, proposed != size)
    }

    // Keep a float's logical size and offset when the backing scale changes.
    package func translated(from old: Panel, to new: Panel, minimum: Minimum) throws(PlanError) -> Self {
        let canvas = new.usable
        guard valid, old.usable.valid, canvas.valid, (1...8).contains(old.scale), (1...8).contains(new.scale),
              minimum.valid, canvas.fits(minimum) else { throw .refused(.infeasible) }
        func convert(_ pixels: Int) -> Int { pixels * new.scale / old.scale }
        let w = max(minimum.width, min(convert(width), canvas.width))
        let h = max(minimum.height, min(convert(height), canvas.height))
        let left = min(max(0, convert(x - old.usable.x)), canvas.width - w)
        let top = min(max(0, convert(y - old.usable.y)), canvas.height - h)
        return Self(canvas.x + left, canvas.y + top, w, h)
    }
}
