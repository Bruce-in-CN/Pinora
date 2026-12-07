import AppKit

/// Full-screen guide lines through the mouse while nothing is selected yet: a 1pt system-blue line
/// (the selection border's color) over a faint white glow, so it holds on light, dark and colorful content.
/// The lines are shape layers moved on each mouse event, so following the mouse never redraws the screen.
final class CrosshairView: NSView {
    private let glow = CAShapeLayer()
    private let line = CAShapeLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        for (layer, color, width) in [
            (glow, NSColor.white.withAlphaComponent(0.22), CGFloat(3)),
            (line, NSColor.systemBlue.withAlphaComponent(0.9), CGFloat(1)),
        ] {
            layer.fillColor = nil
            layer.strokeColor = color.cgColor
            layer.lineWidth = width
            layer.actions = ["path": NSNull(), "bounds": NSNull(), "position": NSNull()]
            self.layer?.addSublayer(layer)
        }
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// `point` is in this view's coordinates; nil hides the lines.
    func update(at point: NSPoint?) {
        guard let point, bounds.contains(point), let layer else {
            isHidden = true
            return
        }
        let scale = window?.backingScaleFactor ?? 2
        // A 1pt line is `scale` pixels wide: center it on a pixel edge (even widths) or a pixel center
        // (odd widths), so it is always crisp.
        let offset: CGFloat = scale.rounded().truncatingRemainder(dividingBy: 2) == 1 ? 0.5 : 0
        func snap(_ v: CGFloat) -> CGFloat { ((v * scale).rounded(.down) + offset) / scale }
        let x = snap(point.x)
        // Sublayer space is top-left only if the flips along the layer tree add up to that (AppKit flips
        // the overlay's layer, not this one), so ask the layer rather than trusting `isFlipped`.
        let y = snap(layer.contentsAreFlipped() ? point.y : bounds.height - point.y)

        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0, y: y)); path.addLine(to: CGPoint(x: bounds.width, y: y))
        path.move(to: CGPoint(x: x, y: 0)); path.addLine(to: CGPoint(x: x, y: bounds.height))

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for sublayer in [glow, line] {
            sublayer.frame = layer.bounds
            sublayer.contentsScale = scale
            sublayer.path = path
        }
        CATransaction.commit()
        isHidden = false
    }
}

/// The capture cursor: a small white dot with a dark rim, sitting where the guide lines cross.
@MainActor
enum Reticle {
    static let cursor: NSCursor = {
        let size: CGFloat = 9
        let c = size / 2
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { _ in
            NSColor.black.withAlphaComponent(0.45).setFill()
            NSBezierPath(ovalIn: NSRect(x: c - 2.5, y: c - 2.5, width: 5, height: 5)).fill()
            NSColor.white.setFill()
            NSBezierPath(ovalIn: NSRect(x: c - 1.75, y: c - 1.75, width: 3.5, height: 3.5)).fill()
            return true
        }
        return NSCursor(image: image, hotSpot: NSPoint(x: c, y: c))
    }()
}
