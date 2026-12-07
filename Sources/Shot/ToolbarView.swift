import AppKit

/// Floating annotation toolbar, drawn by hand so it can live as a plain subview of the overlay.
/// Row 1: tools, undo / redo, cancel / save / copy. Row 2 (when relevant): colors and stroke widths.
@MainActor
final class ToolbarView: NSView {
    var onTool: ((AnnotationTool) -> Void)?
    var onUndo: (() -> Void)?
    var onRedo: (() -> Void)?
    var onCancel: (() -> Void)?
    var onSave: (() -> Void)?
    var onCopy: (() -> Void)?
    var onColor: ((Int) -> Void)?
    var onWidth: ((Int) -> Void)?
    var onMosaicMode: ((Bool) -> Void)?
    /// Hover text for a slot (nil = hide). The rect is the slot's frame in this view's coordinates.
    var onHover: ((String?, NSRect) -> Void)?

    var activeTool: AnnotationTool? { didSet { needsDisplay = true } }
    var colorIndex = 0 { didSet { needsDisplay = true } }
    var widthIndex = 1 { didSet { needsDisplay = true } }
    var canUndo = false { didSet { needsDisplay = true } }
    var canRedo = false { didSet { needsDisplay = true } }
    /// Last tool the user used: drawn as a faint outline while no tool is active.
    var hintTool: AnnotationTool? { didSet { needsDisplay = true } }
    var mosaicBrush = false { didSet { needsDisplay = true } }
    var showsColors = false { didSet { if oldValue != showsColors { rebuild() } } }
    var showsWidths = false { didSet { if oldValue != showsWidths { rebuild() } } }
    var showsMosaicModes = false { didSet { if oldValue != showsMosaicModes { rebuild() } } }

    private var showsStyleRow: Bool { showsColors || showsWidths || showsMosaicModes }

    private enum Item: Equatable {
        case tool(AnnotationTool), undo, redo, cancel, save, copy
        case color(Int), width(Int)
        case mosaicMode(brush: Bool)
        case separator
    }

    private struct Slot {
        let item: Item
        let rect: NSRect
    }

    private var slots: [Slot] = []
    private(set) var contentSize: NSSize = .zero

    private let pad: CGFloat = 8
    private let gap: CGFloat = 2
    private let buttonSize = NSSize(width: 30, height: 28)
    private let separatorWidth: CGFloat = 11
    private let rowHeight: CGFloat = 36
    private let styleRowHeight: CGFloat = 34

    override init(frame: NSRect) {
        super.init(frame: frame)
        installHoverTracking()
        rebuild()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }

    // MARK: - Layout

    private func rebuild() {
        var result: [Slot] = []
        var x = pad
        let y = (rowHeight - buttonSize.height) / 2

        func place(_ item: Item) {
            if item == .separator {
                result.append(Slot(item: item, rect: NSRect(x: x, y: y, width: separatorWidth, height: buttonSize.height)))
                x += separatorWidth
            } else {
                result.append(Slot(item: item, rect: NSRect(origin: NSPoint(x: x, y: y), size: buttonSize)))
                x += buttonSize.width + gap
            }
        }

        AnnotationTool.allCases.forEach { place(.tool($0)) }
        place(.separator)
        place(.undo); place(.redo)
        place(.separator)
        place(.cancel); place(.save); place(.copy)
        var width = x - gap + pad

        var height = rowHeight
        if showsStyleRow {
            var sx = pad
            let sy = rowHeight + (styleRowHeight - buttonSize.height) / 2
            let swatch = NSSize(width: 26, height: buttonSize.height)
            func separatorIfNeeded() {
                guard sx > pad else { return }
                result.append(Slot(item: .separator, rect: NSRect(x: sx, y: sy, width: separatorWidth, height: buttonSize.height)))
                sx += separatorWidth
            }
            if showsMosaicModes {
                for brush in [false, true] {
                    result.append(Slot(item: .mosaicMode(brush: brush), rect: NSRect(origin: NSPoint(x: sx, y: sy), size: buttonSize)))
                    sx += buttonSize.width + gap
                }
            }
            if showsColors {
                separatorIfNeeded()
                for i in AnnotationPalette.colors.indices {
                    result.append(Slot(item: .color(i), rect: NSRect(origin: NSPoint(x: sx, y: sy), size: swatch)))
                    sx += swatch.width + gap
                }
            }
            if showsWidths {
                separatorIfNeeded()
                for i in AnnotationPalette.lineWidths.indices {
                    result.append(Slot(item: .width(i), rect: NSRect(origin: NSPoint(x: sx, y: sy), size: buttonSize)))
                    sx += buttonSize.width + gap
                }
            }
            width = max(width, sx - gap + pad)
            height += styleRowHeight
        }

        slots = result
        contentSize = NSSize(width: ceil(width), height: height)
        setFrameSize(contentSize)
        needsDisplay = true
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        let bg = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 9, yRadius: 9)
        NSColor(white: 0.13, alpha: 0.96).setFill()
        bg.fill()
        NSColor(white: 1, alpha: 0.16).setStroke()
        bg.lineWidth = 1
        bg.stroke()

        if showsStyleRow {
            NSColor(white: 1, alpha: 0.1).setFill()
            NSRect(x: pad, y: rowHeight - 0.5, width: bounds.width - pad * 2, height: 1).fill()
        }

        for slot in slots { draw(slot) }
    }

    private func draw(_ slot: Slot) {
        let r = slot.rect
        switch slot.item {
        case .separator:
            NSColor(white: 1, alpha: 0.18).setFill()
            NSRect(x: r.midX - 0.5, y: r.minY + 5, width: 1, height: r.height - 10).fill()

        case .tool(let tool):
            let active = activeTool == tool
            if active {
                highlight(r)
            } else if activeTool == nil, hintTool == tool {
                NSColor(white: 1, alpha: 0.3).setStroke()
                let outline = NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6)
                outline.lineWidth = 1
                outline.stroke()
            }
            drawSymbol(tool.symbolName, in: r, color: active ? .white : NSColor(white: 1, alpha: 0.85))

        case .undo: drawSymbol("arrow.uturn.backward", in: r, color: NSColor(white: 1, alpha: canUndo ? 0.85 : 0.28))
        case .redo: drawSymbol("arrow.uturn.forward", in: r, color: NSColor(white: 1, alpha: canRedo ? 0.85 : 0.28))
        case .cancel: drawActionIcon(.cancel, in: r, color: NSColor.systemRed)
        case .save: drawActionIcon(.save, in: r, color: NSColor(white: 1, alpha: 0.85))
        case .copy: drawActionIcon(.copy, in: r, color: NSColor.systemGreen)

        case .color(let i):
            let d: CGFloat = 16
            let dot = NSRect(x: r.midX - d / 2, y: r.midY - d / 2, width: d, height: d)
            AnnotationPalette.colors[i].setFill()
            NSBezierPath(ovalIn: dot).fill()
            NSColor(white: 1, alpha: 0.35).setStroke()
            let outline = NSBezierPath(ovalIn: dot.insetBy(dx: 0.5, dy: 0.5))
            outline.lineWidth = 1
            outline.stroke()
            if i == colorIndex {
                NSColor.white.setStroke()
                let ring = NSBezierPath(ovalIn: dot.insetBy(dx: -3, dy: -3))
                ring.lineWidth = 1.5
                ring.stroke()
            }

        case .mosaicMode(let brush):
            if brush == mosaicBrush { highlight(r) }
            drawSymbol(brush ? "paintbrush" : "square.dashed", in: r, color: .white)

        case .width(let i):
            if i == widthIndex { highlight(r) }
            let d = 4 + CGFloat(i) * 3.5
            NSColor.white.setFill()
            NSBezierPath(ovalIn: NSRect(x: r.midX - d / 2, y: r.midY - d / 2, width: d, height: d)).fill()
        }
    }

    private func highlight(_ r: NSRect) {
        NSColor.systemBlue.withAlphaComponent(0.85).setFill()
        NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6).fill()
    }

    private enum ActionIcon { case cancel, save, copy }

    /// ✕ / download arrow / ✓ drawn as strokes in the same 14×14 box, centered in the slot, so all three
    /// share one size, baseline and weight regardless of how a symbol font would lay them out.
    private func drawActionIcon(_ icon: ActionIcon, in r: NSRect, color: NSColor) {
        let c = NSPoint(x: r.midX, y: r.midY)
        let h: CGFloat = 6.5 // half of the icon box
        let path = NSBezierPath()
        switch icon {
        case .cancel:
            path.move(to: NSPoint(x: c.x - h + 1, y: c.y - h + 1)); path.line(to: NSPoint(x: c.x + h - 1, y: c.y + h - 1))
            path.move(to: NSPoint(x: c.x + h - 1, y: c.y - h + 1)); path.line(to: NSPoint(x: c.x - h + 1, y: c.y + h - 1))
        case .copy:
            path.move(to: NSPoint(x: c.x - h, y: c.y + 0.5))
            path.line(to: NSPoint(x: c.x - h * 0.3, y: c.y + h * 0.65))
            path.line(to: NSPoint(x: c.x + h, y: c.y - h * 0.6))
        case .save:
            path.move(to: NSPoint(x: c.x, y: c.y - h)); path.line(to: NSPoint(x: c.x, y: c.y + h * 0.3))
            path.move(to: NSPoint(x: c.x - h * 0.55, y: c.y - h * 0.25))
            path.line(to: NSPoint(x: c.x, y: c.y + h * 0.35))
            path.line(to: NSPoint(x: c.x + h * 0.55, y: c.y - h * 0.25))
            path.move(to: NSPoint(x: c.x - h, y: c.y + h * 0.3))
            path.line(to: NSPoint(x: c.x - h, y: c.y + h))
            path.line(to: NSPoint(x: c.x + h, y: c.y + h))
            path.line(to: NSPoint(x: c.x + h, y: c.y + h * 0.3))
        }
        path.lineWidth = 2
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        color.setStroke()
        path.stroke()
    }

    private func drawSymbol(_ name: String, in r: NSRect, color: NSColor) {
        let config = NSImage.SymbolConfiguration(pointSize: 15, weight: .medium)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config) else { return }
        let size = image.size
        let target = NSRect(x: r.midX - size.width / 2, y: r.midY - size.height / 2, width: size.width, height: size.height)
        image.draw(in: target, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    // MARK: - Mouse

    override func mouseDown(with event: NSEvent) {
        updateHover(nil)
        let p = convert(event.locationInWindow, from: nil)
        guard let slot = slots.first(where: { $0.item != .separator && $0.rect.contains(p) }) else { return }
        switch slot.item {
        case .tool(let tool): onTool?(tool)
        case .undo: if canUndo { onUndo?() }
        case .redo: if canRedo { onRedo?() }
        case .cancel: onCancel?()
        case .save: onSave?()
        case .copy: onCopy?()
        case .color(let i): onColor?(i)
        case .width(let i): onWidth?(i)
        case .mosaicMode(let brush): onMosaicMode?(brush)
        case .separator: break
        }
    }

    // MARK: - Hover tooltips

    private var hoveredItem: Item?
    private var hoverTimer: Timer?

    private func installHoverTracking() {
        // .inVisibleRect keeps the area in step with the view's size, so it is added once.
        addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self
        ))
    }

    override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        updateHover(slots.first { $0.item != .separator && $0.rect.contains(p) })
    }

    override func mouseExited(with event: NSEvent) { updateHover(nil) }

    /// Moves the hover target; the tooltip appears after a short pause and hides at once on any change.
    private func updateHover(_ slot: Slot?) {
        guard slot?.item != hoveredItem else { return }
        hoveredItem = slot?.item
        hoverTimer?.invalidate()
        hoverTimer = nil
        onHover?(nil, .zero)
        guard let slot, let text = tooltip(for: slot.item) else { return }
        hoverTimer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.onHover?(text, slot.rect) }
        }
    }

    func cancelHover() { updateHover(nil) }

    private func tooltip(for item: Item) -> String? {
        switch item {
        case .tool(let tool): "\(tool.title) (\(tool.key.uppercased()))"
        case .undo: "撤销 (⌘Z)"
        case .redo: "重做 (⇧⌘Z)"
        case .cancel: "取消 (Esc)"
        case .save: "保存 (⌘S)"
        case .copy: "复制 (↩)"
        case .color(let i): ["红色", "黄色", "绿色", "蓝色", "黑色", "白色"][i]
        case .width(let i): ["细", "中", "粗"][i]
        case .mosaicMode(let brush): brush ? "画笔马赛克" : "矩形马赛克"
        case .separator: nil
        }
    }

    override func mouseDragged(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {}
}
