import AppKit
import HalcyonAppearance
import QuartzCore

/// The pointing axis is fixed. Rotate the four equatorial vertices around
/// it and cull the back faces of the two pyramids. The pins orbit at a
/// different period. Rendering depends only on the supplied time.
@MainActor
package enum SelectorMark {
    package enum Direction { case right, up }

    package static func draw(in box: CGRect, toward direction: Direction, theme: DesktopTheme,
                             elapsed: TimeInterval? = nil) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        c.saveGState()
        defer { c.restoreGState() }
        c.translateBy(x: box.midX, y: box.midY)
        if direction == .up { c.rotate(by: -.pi / 2) }
        let scale = min(box.width, box.height) / 56
        c.scaleBy(x: scale, y: scale)
        let t = elapsed ?? 0, angle = t * 2 * .pi / 4.8, orbit = t * 2 * .pi / 3.2
        c.translateBy(x: -28 - (elapsed == nil ? 0 : 3.36 * cos(angle * 2)), y: 0)
        let colors = theme.rooftops
        let ink = NSColor.ink(colors.selection)
        let shade = NSColor.ink(colors.selectorShadow), light = NSColor.ink(colors.selectorLight)
        func tint(_ value: CGFloat) -> CGColor {
            let amount = min(1, abs(value))
            return (ink.blended(withFraction: amount, of: value < 0 ? shade : light) ?? ink).cgColor
        }
        let dy = elapsed == nil ? 10 : 11.6 * cos(orbit), dz = 11.6 * sin(orbit)
        func pin(_ sign: CGFloat) {
            let z = sign * dz, width = 4.8 + z * 0.064
            c.setFillColor(z < 0 ? tint(-0.44) : ink.cgColor)
            c.fill(CGRect(x: 40 - z * 0.25 - width / 2, y: sign * dy - width / 2, width: width, height: width))
        }
        pin(dz > 0 ? -1 : 1)
        c.saveGState()
        // Cut the eye by clipping the facets. Never clear the paper below.
        c.addRect(CGRect(x: 0, y: -22, width: 56, height: 44))
        c.addEllipse(in: CGRect(x: 20.4, y: -3.6, width: 7.2, height: 7.2))
        c.clip(using: .evenOdd)
        if elapsed == nil {
            c.setFillColor(ink.cgColor)
            c.move(to: CGPoint(x: 8, y: 0))
            c.addLine(to: CGPoint(x: 24, y: -12))
            c.addLine(to: CGPoint(x: 52, y: 0))
            c.addLine(to: CGPoint(x: 24, y: 12))
            c.closePath()
            c.fillPath()
        } else {
            c.setLineJoin(.round)
            c.setLineWidth(1)
            var y: CGFloat = -12 * cos(angle), z: CGFloat = 12 * sin(angle)
            for _ in 0..<4 {
                let u = z, v = -y
                let ny = (y + u) / (12 * sqrt(2)), nz = (z + v) / (12 * sqrt(2))
                for tip: CGFloat in [8, 52] {
                    let slope = 12 / (sqrt(2) * (tip - 24))
                    guard nz + 0.25 * slope > 0 else { continue }
                    let luminance = (-0.43 * slope - 0.77 * ny + 0.47 * nz) / sqrt(1 + slope * slope)
                    let color = tint((115 * luminance - 16) / 128)
                    c.setFillColor(color)
                    c.setStrokeColor(color)
                    c.move(to: CGPoint(x: tip, y: 0))
                    c.addLine(to: CGPoint(x: 24 - z * 0.25, y: y))
                    c.addLine(to: CGPoint(x: 24 - v * 0.25, y: u))
                    c.closePath()
                    c.drawPath(using: .fillStroke)
                }
                (y, z) = (u, v)
            }
        }
        c.restoreGState()
        pin(dz > 0 ? 1 : -1)
    }
}

/// A decorative child with a small backing surface. Its display link
/// exists only while the containing panel is visible and motion is allowed.
@MainActor
package final class SelectorView: NSView {
    private var link: CADisplayLink?
    private var time: TimeInterval?
    private let direction: SelectorMark.Direction
    private var theme: DesktopTheme
    private var observing = false
    private var origin: CFTimeInterval = 0

    package init(theme: DesktopTheme, direction: SelectorMark.Direction, size: CGFloat) {
        self.direction = direction
        self.theme = theme
        super.init(frame: CGRect(x: 0, y: 0, width: size, height: size))
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { nil }
    override public var isFlipped: Bool { true }
    override public func hitTest(_ point: NSPoint) -> NSView? { nil }

    package func point(at center: CGPoint, theme next: DesktopTheme, animated: Bool = false) {
        if theme != next { theme = next; needsDisplay = true }
        let target = CGPoint(x: center.x - bounds.midX, y: center.y - bounds.midY)
        guard target != frame.origin else { return }
        // Install the hit-independent destination immediately. Use only
        // the x displacement so an interrupted slide resumes at the drawn
        // position even if AppKit defers layout of the backing layer.
        let start = frame.origin
        let residual = layer.map { ($0.presentation()?.position.x ?? $0.position.x) - $0.position.x } ?? 0
        setFrameOrigin(target)
        guard animated, link != nil, start.y == target.y, let layer else {
            layer?.removeAnimation(forKey: "selection")
            return
        }
        let slide = CABasicAnimation(keyPath: "position.x")
        slide.isAdditive = true
        slide.fromValue = start.x + residual - target.x
        slide.toValue = 0
        slide.duration = 0.14
        slide.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(slide, forKey: "selection")
    }

    override public func viewWillMove(toWindow newWindow: NSWindow?) {
        if observing {
            NotificationCenter.default.removeObserver(self)
            NSWorkspace.shared.notificationCenter.removeObserver(self)
            observing = false
        }
        stop()
        super.viewWillMove(toWindow: newWindow)
    }

    override public func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window, !observing else { return }
        wantsLayer = true
        observing = true
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(update), name: NSWindow.didChangeOcclusionStateNotification,
                           object: window)
        center.addObserver(self, selector: #selector(stop), name: NSWindow.willCloseNotification, object: window)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(update),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        update()
    }

    override public func viewDidHide() { super.viewDidHide(); stop() }
    override public func viewDidUnhide() { super.viewDidUnhide(); update() }

    @objc private func update() {
        guard let window, !isHiddenOrHasHiddenAncestor, window.occlusionState.contains(.visible),
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { stop(); return }
        guard link == nil else { return }
        let driver = displayLink(target: self, selector: #selector(tick(_:)))
        driver.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 24)
        origin = CACurrentMediaTime()
        driver.add(to: .main, forMode: .common)
        link = driver
    }

    @objc private func tick(_ sender: CADisplayLink) {
        guard link === sender else { return }
        time = max(0, sender.targetTimestamp - origin)
        needsDisplay = true
    }

    @objc private func stop() {
        link?.invalidate()
        link = nil
        layer?.removeAnimation(forKey: "selection")
        if time != nil { time = nil; needsDisplay = true }
    }

    override public func draw(_ dirtyRect: NSRect) {
        SelectorMark.draw(in: bounds, toward: direction, theme: theme, elapsed: time)
    }
}
