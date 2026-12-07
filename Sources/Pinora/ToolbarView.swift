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

    /// The buttons that end the capture; pressing one (or its shortcut) flashes it before it runs.
    enum FinishAction { case cancel, save, copy }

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
    /// The finish button that was pressed; set until the capture closes (or comes back after a cancelled save).
    private var pressedAction: FinishAction?
    private let flashView = ActionFlashView()
    /// Layer order, bottom to top: the panel background (this view), the hover box, the buttons, the press flash.
    private let hoverBox = HoverBoxView()
    private lazy var slotsView = SlotsView { [unowned self] in for slot in self.slots { self.draw(slot) } }
    var isShowingPressFeedback: Bool { pressedAction != nil }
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
        slotsView.autoresizingMask = [.width, .height]
        flashView.isHidden = true
        for view in [hoverBox, slotsView, flashView] { addSubview(view) }
        rebuild()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    override var isFlipped: Bool { true }

    /// Every state change marks this view dirty; the buttons live in their own view, and the hover box may
    /// need to follow (a tool that just became active, undo that just became unavailable).
    override var needsDisplay: Bool {
        didSet {
            guard needsDisplay else { return }
            slotsView.needsDisplay = true
            refreshHoverBox()
        }
    }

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
        slotsView.frame = bounds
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
        // The buttons are drawn by `slotsView`, above the hover box.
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
        case .cancel: Self.drawActionIcon(.cancel, in: r, color: .systemRed)
        case .save: Self.drawActionIcon(.save, in: r, color: NSColor(white: 1, alpha: 0.85))
        case .copy: Self.drawActionIcon(.copy, in: r, color: .systemGreen)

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

    /// Hover box colors for a button: finish buttons take a tint of their own color. Nil for disabled
    /// undo / redo and for a button that is already highlighted.
    private func hoverStyle(for item: Item) -> (fill: NSColor, border: NSColor)? {
        switch item {
        case .separator: nil
        case .tool(let tool) where tool == activeTool: nil
        case .mosaicMode(let brush) where brush == mosaicBrush: nil
        case .width(let i) where i == widthIndex: nil
        case .undo where !canUndo, .redo where !canRedo: nil
        case .cancel: (NSColor.systemRed.withAlphaComponent(0.16), NSColor.systemRed.withAlphaComponent(0.6))
        case .save: (NSColor.systemBlue.withAlphaComponent(0.2), NSColor.systemBlue.withAlphaComponent(0.7))
        case .copy: (NSColor.systemGreen.withAlphaComponent(0.16), NSColor.systemGreen.withAlphaComponent(0.6))
        default: (NSColor(white: 1, alpha: 0.1), NSColor(white: 1, alpha: 0.3))
        }
    }

    private func refreshHoverBox() {
        guard let item = hoverHighlight, let style = hoverStyle(for: item),
              let slot = slots.first(where: { $0.item == item }) else {
            return hoverBox.hide()
        }
        hoverBox.show(in: slot.rect, fill: style.fill, border: style.border)
    }

    private func highlight(_ r: NSRect) {
        NSColor.systemBlue.withAlphaComponent(0.85).setFill()
        NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6).fill()
    }

    /// ✕ / download arrow / ✓ drawn as strokes in the same 14×14 box, centered in the slot, so all three
    /// share one size, baseline and weight regardless of how a symbol font would lay them out.
    static func drawActionIcon(_ icon: FinishAction, in r: NSRect, color: NSColor) {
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

    /// Pops the button and runs its action right away (clicks and keyboard shortcuts alike). The pop is a
    /// Core Animation animation, so it keeps running smoothly while the export and the write block the main thread.
    func press(_ action: FinishAction) {
        guard !isShowingPressFeedback else { return }
        let handler: (() -> Void)?
        let item: Item
        switch action {
        case .cancel: (handler, item) = (onCancel, .cancel)
        case .save: (handler, item) = (onSave, .save)
        case .copy: (handler, item) = (onCopy, .copy)
        }
        guard let handler, let slot = slots.first(where: { $0.item == item }) else { return }
        updateHover(nil)
        pressedAction = action
        flashView.show(action, in: slot.rect)
        // One run-loop turn, so the pop is committed to the screen before the heavy work starts.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.pressedAction == action else { return }
            handler()
        }
    }

    /// Back to normal: the capture continues (a failed export, a cancelled save panel, another screen took over).
    func clearPress() {
        pressedAction = nil
        flashView.hide()
    }

    override func mouseDown(with event: NSEvent) {
        guard !isShowingPressFeedback else { return }
        updateHover(nil)
        let p = convert(event.locationInWindow, from: nil)
        guard let slot = slots.first(where: { $0.item != .separator && $0.rect.contains(p) }) else { return }
        switch slot.item {
        case .tool(let tool): onTool?(tool)
        case .undo: if canUndo { onUndo?() }
        case .redo: if canRedo { onRedo?() }
        case .cancel: press(.cancel)
        case .save: press(.save)
        case .copy: press(.copy)
        case .color(let i): onColor?(i)
        case .width(let i): onWidth?(i)
        case .mosaicMode(let brush): onMosaicMode?(brush)
        case .separator: break
        }
    }

    // MARK: - Hover tooltips

    private var hoveredItem: Item?
    /// The button under the mouse, drawn with a hover background. Unlike the tooltip it stays on after a click.
    private var hoverHighlight: Item? { didSet { if oldValue != hoverHighlight { refreshHoverBox() } } }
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
        guard !isShowingPressFeedback else { return }
        let p = convert(event.locationInWindow, from: nil)
        let slot = slots.first { $0.item != .separator && $0.rect.contains(p) }
        hoverHighlight = slot?.item
        updateHover(slot)
    }

    override func mouseExited(with event: NSEvent) {
        hoverHighlight = nil
        updateHover(nil)
    }

    override func viewDidHide() {
        super.viewDidHide()
        hoverHighlight = nil // don't come back lit up on the next selection
        hoverBox.hide(animated: false)
    }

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

/// Draws the buttons through the toolbar, so they sit above the hover box.
private final class SlotsView: NSView {
    private let drawSlots: @MainActor () -> Void

    init(draw: @escaping @MainActor () -> Void) {
        drawSlots = draw
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) { drawSlots() }
}

/// Rounded box with a thin border behind the button under the mouse. It fades in where it appears, glides
/// from button to button while the mouse moves along the toolbar, and fades out when the mouse leaves.
private final class HoverBoxView: NSView {
    private var isShown = false
    private var shownRect: NSRect = .zero
    private var shownFill: NSColor?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.borderWidth = 1
        alphaValue = 0
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(in rect: NSRect, fill: NSColor, border: NSColor) {
        guard !isShown || rect != shownRect || fill != shownFill else { return }
        let wasShown = isShown
        (isShown, shownRect, shownFill) = (true, rect, fill)

        if !wasShown {
            // Appear in place: jump there with no animation, then fade in.
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            frame = rect
            layer?.backgroundColor = fill.cgColor
            layer?.borderColor = border.cgColor
            CATransaction.commit()
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = wasShown ? 0.14 : 0.16
            context.timingFunction = CAMediaTimingFunction(name: wasShown ? .easeInEaseOut : .easeOut)
            context.allowsImplicitAnimation = true
            if wasShown {
                animator().frame = rect
                layer?.backgroundColor = fill.cgColor
                layer?.borderColor = border.cgColor
            }
            animator().alphaValue = 1
        }
    }

    func hide(animated: Bool = true) {
        guard isShown || !animated else { return }
        isShown = false
        guard animated else {
            layer?.removeAllAnimations()
            alphaValue = 0
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().alphaValue = 0
        }
    }
}

/// The pressed finish button: filled with its color, white icon, popping in with a quick spring.
private final class ActionFlashView: NSView {
    private var action: ToolbarView.FinishAction = .copy

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ action: ToolbarView.FinishAction, in rect: NSRect) {
        self.action = action
        wantsLayer = true
        frame = rect
        isHidden = false
        display() // content in the layer now, not at the next draw pass
        guard let layer else { return }

        // View layers keep their own anchor point, so scale about the center explicitly.
        let px = rect.width * (0.5 - layer.anchorPoint.x)
        let py = rect.height * (0.5 - layer.anchorPoint.y)
        func scale(_ s: CGFloat) -> NSValue {
            var t = CATransform3DMakeTranslation(px, py, 0)
            t = CATransform3DScale(t, s, s, 1)
            t = CATransform3DTranslate(t, -px, -py, 0)
            return NSValue(caTransform3D: t)
        }
        let pop = CAKeyframeAnimation(keyPath: "transform")
        pop.values = [scale(0.78), scale(1.1), scale(1)]
        pop.keyTimes = [0, 0.45, 1]
        pop.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeInEaseOut)]
        pop.duration = 0.22
        let fadeIn = CABasicAnimation(keyPath: "opacity")
        fadeIn.fromValue = 0.4
        fadeIn.toValue = 1
        fadeIn.duration = 0.08
        layer.add(pop, forKey: "pop")
        layer.add(fadeIn, forKey: "fadeIn")
    }

    func hide() {
        layer?.removeAllAnimations()
        isHidden = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let fill: NSColor = switch action {
        case .cancel: .systemRed
        case .save: .systemBlue
        case .copy: .systemGreen
        }
        fill.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
        ToolbarView.drawActionIcon(action, in: bounds, color: .white)
    }
}
