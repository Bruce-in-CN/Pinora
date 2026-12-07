import AppKit

/// Small dark bubble shown near the toolbar. Never takes mouse events.
final class TooltipView: NSView {
    private var text = ""
    private let font = NSFont.systemFont(ofSize: 11)
    private let padding = NSSize(width: 8, height: 4)

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func setText(_ newText: String) {
        text = newText
        let size = (text as NSString).size(withAttributes: [.font: font])
        setFrameSize(NSSize(width: ceil(size.width) + padding.width * 2, height: ceil(size.height) + padding.height * 2))
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(white: 0.08, alpha: 0.92).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 5, yRadius: 5).fill()
        (text as NSString).draw(
            at: NSPoint(x: padding.width, y: padding.height),
            withAttributes: [.font: font, .foregroundColor: NSColor.white]
        )
    }
}

/// Hint shown near the top of the screen while no selection exists; fades out by itself.
final class HintPillView: NSView {
    private let text: String
    private let font = NSFont.systemFont(ofSize: 13, weight: .medium)
    private let padding = NSSize(width: 16, height: 8)

    init(text: String) {
        self.text = text
        let size = (text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium)])
        super.init(frame: NSRect(x: 0, y: 0, width: ceil(size.width) + 32, height: ceil(size.height) + 16))
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(white: 0.08, alpha: 0.82).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2).fill()
        NSColor(white: 1, alpha: 0.18).setStroke()
        let outline = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: bounds.height / 2, yRadius: bounds.height / 2)
        outline.lineWidth = 1
        outline.stroke()
        (text as NSString).draw(
            at: NSPoint(x: padding.width, y: padding.height),
            withAttributes: [.font: font, .foregroundColor: NSColor.white]
        )
    }
}
