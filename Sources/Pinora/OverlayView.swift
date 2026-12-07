import AppKit

enum OverlayResult {
    case cancel
    case copy(NSImage)
    case save(NSImage)
}

enum OverlayState {
    case selecting   // no selection yet, or one is being dragged out
    case annotating  // selection fixed; toolbar visible
    case editingText // inline text field is active
}

private enum SelectionHandle: CaseIterable {
    case topLeft, topRight, bottomRight, bottomLeft, top, right, bottom, left

    func point(in r: NSRect) -> NSPoint {
        switch self {
        case .topLeft: NSPoint(x: r.minX, y: r.minY)
        case .top: NSPoint(x: r.midX, y: r.minY)
        case .topRight: NSPoint(x: r.maxX, y: r.minY)
        case .right: NSPoint(x: r.maxX, y: r.midY)
        case .bottomRight: NSPoint(x: r.maxX, y: r.maxY)
        case .bottom: NSPoint(x: r.midX, y: r.maxY)
        case .bottomLeft: NSPoint(x: r.minX, y: r.maxY)
        case .left: NSPoint(x: r.minX, y: r.midY)
        }
    }

    var movesLeft: Bool { self == .left || self == .topLeft || self == .bottomLeft }
    var movesRight: Bool { self == .right || self == .topRight || self == .bottomRight }
    var movesTop: Bool { self == .top || self == .topLeft || self == .topRight }
    var movesBottom: Bool { self == .bottom || self == .bottomLeft || self == .bottomRight }

    var cursor: NSCursor {
        switch self {
        case .top, .bottom: .resizeUpDown
        case .left, .right: .resizeLeftRight
        default: .crosshair
        }
    }

    func resized(_ r: NSRect, to p: NSPoint) -> NSRect {
        var minX = r.minX, maxX = r.maxX, minY = r.minY, maxY = r.maxY
        if movesLeft { minX = p.x }
        if movesRight { maxX = p.x }
        if movesTop { minY = p.y }
        if movesBottom { maxY = p.y }
        return NSRect(x: min(minX, maxX), y: min(minY, maxY), width: abs(maxX - minX), height: abs(maxY - minY))
    }
}

private enum AnnotationHandle {
    case corner(SelectionHandle)
    case arrowStart, arrowEnd
}

private enum DragMode {
    case none
    case newSelection(start: NSPoint)
    case moveSelection(origin: NSRect, from: NSPoint)
    case resize(SelectionHandle, origin: NSRect)
    case drawing
    case moveAnnotation(id: UUID, last: NSPoint, checkpointed: Bool)
    case resizeAnnotation(id: UUID, handle: AnnotationHandle, origin: CGRect, checkpointed: Bool)
}

/// Shows the frozen screen, dims it, and lets the user select a region and annotate it in place.
/// Coordinates are flipped (origin top-left) to match CGImage pixel space.
final class OverlayView: NSView {
    var onFinish: ((OverlayResult) -> Void)?
    var onSelectionStarted: (() -> Void)?

    private let snapshot: DisplaySnapshot
    private(set) var state: OverlayState = .selecting { didSet { updateCrosshair() } }
    private var selection: NSRect? { didSet { if (oldValue == nil) != (selection == nil) { updateCrosshair() } } }
    private var mouse: NSPoint = .zero
    /// The mouse is over this screen (each screen has its own overlay).
    private var mouseInside = false
    private let crosshair = CrosshairView(frame: .zero)
    private var drag: DragMode = .none

    private let store = AnnotationStore()
    private var tool: AnnotationTool?   // every capture starts with no tool active
    private var selectedID: UUID?
    private var draft: Annotation?
    private var mosaicImage: CGImage?

    private let toolbar = ToolbarView(frame: .zero)
    private let tooltip = TooltipView(frame: .zero)
    private let hint = HintPillView(text: "拖拽选择区域 · 单击选择窗口 · Esc 取消")
    private var hintTimer: Timer?

    /// Window rects on this screen in view coordinates, front to back (set once per capture).
    var windowRects: [NSRect] = []
    /// What a click would select right now (the window under the mouse, else the whole screen).
    private var hoverRect: NSRect?
    /// Target captured at mouse-down; used if the press turns out to be a click rather than a drag.
    private var clickRect: NSRect?
    private var textView: AnnotationTextView?
    private var editingOriginal: Annotation?
    private var editingColorIndex = 0
    private var wrapWidth: CGFloat = 0
    private var editingWidthIndex = 1

    /// Dim over the frozen screen while nothing is selected (0 = untouched screen).
    private var idleDimAlpha: CGFloat { AppSettings.shared.idleDimAlpha }
    /// Dim outside the selection once one exists.
    private let selectedDimAlpha: CGFloat = 0.28

    private let minSize: CGFloat = 4
    private let handleHit: CGFloat = 7

    init(snapshot: DisplaySnapshot) {
        self.snapshot = snapshot
        super.init(frame: NSRect(origin: .zero, size: snapshot.screen.frame.size))
        wantsLayer = true
        addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect, .cursorUpdate],
            owner: self
        ))
        crosshair.frame = bounds
        crosshair.autoresizingMask = [.width, .height]
        addSubview(crosshair) // first, so the toolbar and the hint sit above the lines
        toolbar.isHidden = true
        addSubview(toolbar)
        tooltip.isHidden = true
        addSubview(tooltip)
        hint.isHidden = true
        addSubview(hint)
        wireToolbar()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func cursorUpdate(with event: NSEvent) { updateCursor(at: convert(event.locationInWindow, from: nil)) }

    /// Called on the screen under the mouse when capture starts: first hover target and the hint pill.
    func activate() {
        if let w = window { mouse = convert(w.mouseLocationOutsideOfEventStream, from: nil) }
        mouseInside = bounds.contains(mouse)
        updateHover()
        updateCrosshair()
        showHint()
    }

    /// Guide lines only before anything is selected, and only on the screen the mouse is on.
    private func updateCrosshair() {
        let show = state == .selecting && selection == nil && mouseInside
        crosshair.update(at: show ? mouse : nil)
    }

    private func windowRect(at p: NSPoint) -> NSRect {
        windowRects.first { $0.contains(p) } ?? bounds
    }

    private func updateHover() {
        let target: NSRect? = (state == .selecting && selection == nil && bounds.contains(mouse)) ? windowRect(at: mouse) : nil
        if target != hoverRect {
            hoverRect = target
            needsDisplay = true
        }
    }

    override func mouseEntered(with event: NSEvent) {
        mouse = convert(event.locationInWindow, from: nil)
        mouseInside = true
        updateHover()
        updateCrosshair()
    }

    override func mouseExited(with event: NSEvent) {
        mouseInside = false
        updateCrosshair()
        if hoverRect != nil { hoverRect = nil; needsDisplay = true }
    }

    private func showHint() {
        guard AppSettings.shared.showHint else { return }
        hintTimer?.invalidate()
        hint.frame.origin = NSPoint(x: ((bounds.width - hint.frame.width) / 2).rounded(), y: 48)
        hint.alphaValue = 1
        hint.isHidden = false
        hintTimer = Timer.scheduledTimer(withTimeInterval: 4, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.hideHint() }
        }
    }

    private func hideHint() {
        hintTimer?.invalidate()
        hintTimer = nil
        guard !hint.isHidden else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.4
            hint.animator().alphaValue = 0
        }
        // Hidden for good once the fade is over (events never reach it anyway).
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
            guard let self, hintTimer == nil else { return }
            hint.isHidden = true
        }
    }

    /// Drops everything (selection, annotations, editor) — used when another screen takes over.
    func clearSelection() {
        toolbar.clearPress()
        discardTextEditor()
        selection = nil
        drag = .none
        draft = nil
        selectedID = nil
        store.reset()
        state = .selecting
        toolbar.isHidden = true
        updateHover()
        needsDisplay = true
    }

    // MARK: - Toolbar wiring

    private func wireToolbar() {
        toolbar.onTool = { [weak self] in self?.setTool(self?.tool == $0 ? nil : $0) }
        toolbar.onUndo = { [weak self] in self?.undo() }
        toolbar.onRedo = { [weak self] in self?.redo() }
        toolbar.onCancel = { [weak self] in self?.onFinish?(.cancel) }
        toolbar.onSave = { [weak self] in self?.finish(copy: false) }
        toolbar.onCopy = { [weak self] in self?.finish(copy: true) }
        toolbar.onColor = { [weak self] in self?.setColor($0) }
        toolbar.onWidth = { [weak self] in self?.setWidth($0) }
        toolbar.onMosaicMode = { [weak self] in self?.setMosaicBrush($0) }
        toolbar.onHover = { [weak self] text, slotRect in self?.showTooltip(text, slotRect: slotRect) }
        toolbar.hintTool = AnnotationSession.tool
    }

    private var selectedAnnotation: Annotation? { store.annotation(id: selectedID) }

    private func syncToolbar() {
        let selected = selectedAnnotation
        toolbar.activeTool = tool
        toolbar.colorIndex = selected?.colorIndex ?? AnnotationSession.colorIndex
        toolbar.widthIndex = selected?.widthIndex ?? AnnotationSession.widthIndex
        toolbar.canUndo = store.canUndo
        toolbar.canRedo = store.canRedo
        let colors = (tool?.usesStyle ?? false) || (selected?.usesColor ?? false)
        toolbar.mosaicBrush = AnnotationSession.mosaicBrush
        toolbar.hintTool = AnnotationSession.tool
        toolbar.showsColors = colors
        toolbar.showsWidths = colors || (tool == .mosaic && AnnotationSession.mosaicBrush) || (selected?.usesWidth ?? false)
        toolbar.showsMosaicModes = tool == .mosaic
        layoutToolbar()
    }

    private var toolbarVisible: Bool { selection != nil && state != .selecting }

    /// Right under the selection; flips above, or inside the bottom edge, when there is no room.
    private func layoutToolbar() {
        guard let sel = selection, state != .selecting else {
            toolbar.isHidden = true
            return
        }
        toolbar.isHidden = false
        let size = toolbar.contentSize
        let gap: CGFloat = 8, margin: CGFloat = 8
        let x = min(max(sel.maxX - size.width, margin), max(margin, bounds.width - size.width - margin))
        var y = sel.maxY + gap
        if y + size.height > bounds.height - margin {
            let above = sel.minY - gap - size.height
            y = above >= margin ? above : sel.maxY - size.height - gap
            y = min(max(y, margin), max(margin, bounds.height - size.height - margin))
        }
        toolbar.frame = NSRect(x: x, y: y, width: size.width, height: size.height).integral
        toolbar.cancelHover()
    }

    private func showTooltip(_ text: String?, slotRect: NSRect) {
        guard let text else { tooltip.isHidden = true; return }
        tooltip.setText(text)
        let size = tooltip.frame.size
        let anchor = NSRect(x: toolbar.frame.minX + slotRect.minX, y: toolbar.frame.minY + slotRect.minY,
                            width: slotRect.width, height: slotRect.height)
        let x = min(max(anchor.midX - size.width / 2, 4), bounds.width - size.width - 4)
        var y = toolbar.frame.maxY + 6
        if y + size.height > bounds.height - 4 { y = toolbar.frame.minY - size.height - 6 }
        tooltip.setFrameOrigin(NSPoint(x: x, y: max(4, y)))
        tooltip.isHidden = false
    }

    // MARK: - Tool / style actions

    private func setTool(_ newTool: AnnotationTool?) {
        guard state != .editingText else { return }
        tool = newTool
        if let newTool { AnnotationSession.tool = newTool }
        selectedID = nil
        syncToolbar()
        needsDisplay = true
        updateCursor(at: mouse)
    }

    private func setColor(_ index: Int) {
        commitText()
        AnnotationSession.colorIndex = index
        if let id = selectedID, selectedAnnotation?.usesColor == true {
            store.checkpoint()
            store.update(id: id) { $0.colorIndex = index }
        }
        syncToolbar()
        needsDisplay = true
    }

    private func setWidth(_ index: Int) {
        commitText()
        AnnotationSession.widthIndex = index
        if let id = selectedID, selectedAnnotation?.usesWidth == true {
            store.checkpoint()
            store.update(id: id) { $0.widthIndex = index }
        }
        syncToolbar()
        needsDisplay = true
    }

    private func setMosaicBrush(_ brush: Bool) {
        AnnotationSession.mosaicBrush = brush
        syncToolbar()
    }

    private func undo() {
        commitText()
        store.undo()
        afterHistoryChange()
    }

    private func redo() {
        commitText()
        store.redo()
        afterHistoryChange()
    }

    private func afterHistoryChange() {
        if selectedAnnotation == nil { selectedID = nil }
        syncToolbar()
        needsDisplay = true
    }

    private func deleteSelectedAnnotation() {
        guard let id = selectedID else { return }
        store.remove(id: id)
        selectedID = nil
        syncToolbar()
        needsDisplay = true
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        // The frozen screen lives in a layer underneath (FrozenImageView); this view only paints on top.
        guard let sel = selection else {
            if state == .selecting, let target = hoverRect {
                // Window (or whole screen) under the mouse: selection-style dim around it plus a blue border.
                let dimPath = NSBezierPath(rect: bounds)
                dimPath.append(NSBezierPath(rect: target))
                dimPath.windingRule = .evenOdd
                NSColor.black.withAlphaComponent(selectedDimAlpha).setFill()
                dimPath.fill()
                NSColor.systemBlue.setStroke()
                let border = NSBezierPath(rect: target.insetBy(dx: 1, dy: 1))
                border.lineWidth = 2
                border.stroke()
                drawSizeLabel(for: target)
                return
            }
            if idleDimAlpha > 0 {
                NSColor.black.withAlphaComponent(idleDimAlpha).setFill()
                bounds.fill()
            }
            return
        }

        let path = NSBezierPath(rect: bounds)
        path.append(NSBezierPath(rect: sel))
        path.windingRule = .evenOdd
        NSColor.black.withAlphaComponent(selectedDimAlpha).setFill()
        path.fill()

        // Annotations travel with the selection (stored relative to its top-left) and are clipped to it,
        // exactly like the exported image.
        ctx.saveGState()
        ctx.clip(to: sel)
        ctx.translateBy(x: sel.minX, y: sel.minY)
        var visible = store.items
        if let draft { visible.append(draft) }
        AnnotationRenderer.draw(
            visible, mosaic: mosaicImage,
            canvas: bounds.offsetBy(dx: -sel.minX, dy: -sel.minY),
            hiding: editingOriginal?.id
        )
        ctx.restoreGState()

        NSColor.systemBlue.setStroke()
        let border = NSBezierPath(rect: sel.insetBy(dx: -0.5, dy: -0.5))
        border.lineWidth = 1
        border.stroke()

        if let a = selectedAnnotation, a.id != editingOriginal?.id {
            let box = NSBezierPath(rect: a.bounds.offsetBy(dx: sel.minX, dy: sel.minY).insetBy(dx: -3, dy: -3))
            box.lineWidth = 1
            box.setLineDash([4, 3], count: 2, phase: 0)
            NSColor.white.setStroke()
            box.stroke()
        }

        if state == .annotating && tool == nil {
            if let a = selectedAnnotation, a.id != editingOriginal?.id {
                for (_, point) in annotationHandles(for: a, origin: sel.origin) { drawHandle(at: point, round: true) }
            }
            drawHandles(for: sel)
        }
        drawSizeLabel(for: sel)
    }

    private func drawHandles(for sel: NSRect) {
        for handle in SelectionHandle.allCases { drawHandle(at: handle.point(in: sel), round: false) }
    }

    private func drawHandle(at p: NSPoint, round: Bool) {
        let r = NSRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8)
        let shape = round ? NSBezierPath(ovalIn: r.insetBy(dx: 0.5, dy: 0.5)) : NSBezierPath(rect: r.insetBy(dx: 0.5, dy: 0.5))
        NSColor.white.setFill()
        shape.fill()
        (round ? NSColor.systemOrange : NSColor.systemBlue).setStroke()
        shape.lineWidth = 1
        shape.stroke()
    }

    /// Resize handles of an annotation, in view coordinates. Rect-like objects get 8, arrows their 2 endpoints.
    private func annotationHandles(for a: Annotation, origin: NSPoint) -> [(AnnotationHandle, NSPoint)] {
        func toView(_ p: CGPoint) -> NSPoint { NSPoint(x: p.x + origin.x, y: p.y + origin.y) }
        switch a.kind {
        case .arrow:
            return [(.arrowStart, toView(a.p0)), (.arrowEnd, toView(a.p1))]
        case .rectangle, .ellipse, .mosaic:
            if a.kind == .mosaic, a.brush { return [] }
            let r = a.rect
            return SelectionHandle.allCases.map { (.corner($0), toView($0.point(in: r))) }
        default:
            return []
        }
    }

    private func annotationHandle(at p: NSPoint, for a: Annotation, origin: NSPoint) -> AnnotationHandle? {
        annotationHandles(for: a, origin: origin).first {
            abs($0.1.x - p.x) <= handleHit && abs($0.1.y - p.y) <= handleHit
        }?.0
    }

    // MARK: - Shift constraints

    /// Snaps the direction `start → p` to a multiple of 45°, keeping the point inside `limit`.
    private func snapped(from start: NSPoint, to p: NSPoint, limit: NSRect) -> NSPoint {
        let dx = p.x - start.x, dy = p.y - start.y
        var length = hypot(dx, dy)
        guard length > 0 else { return p }
        let step = CGFloat.pi / 4
        let angle = (atan2(dy, dx) / step).rounded() * step
        let cx = cos(angle), cy = sin(angle)
        let fitX = abs(cx) < 1e-6 ? CGFloat.infinity : (cx > 0 ? limit.maxX - start.x : start.x - limit.minX) / abs(cx)
        let fitY = abs(cy) < 1e-6 ? CGFloat.infinity : (cy > 0 ? limit.maxY - start.y : start.y - limit.minY) / abs(cy)
        length = max(0, min(length, fitX, fitY))
        return NSPoint(x: start.x + cx * length, y: start.y + cy * length)
    }

    /// Makes `start → p` a square (equal sides), keeping the corner inside `limit`.
    private func squared(from start: NSPoint, to p: NSPoint, limit: NSRect) -> NSPoint {
        let dx = p.x - start.x, dy = p.y - start.y
        let sx: CGFloat = dx < 0 ? -1 : 1, sy: CGFloat = dy < 0 ? -1 : 1
        let roomX = sx > 0 ? limit.maxX - start.x : start.x - limit.minX
        let roomY = sy > 0 ? limit.maxY - start.y : start.y - limit.minY
        let side = max(0, min(max(abs(dx), abs(dy)), roomX, roomY))
        return NSPoint(x: start.x + sx * side, y: start.y + sy * side)
    }

    private func drawSizeLabel(for sel: NSRect) {
        let px = pixelRect(for: sel)
        let text = "\(Int(px.width)) × \(Int(px.height))" as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.white,
        ]
        let size = text.size(withAttributes: attrs)
        let pad: CGFloat = 6
        let w = size.width + pad * 2, h = size.height + pad
        var bg = NSRect(x: sel.minX, y: sel.minY - h - 4, width: w, height: h)
        // Keep it on screen and out of the toolbar's way.
        if bg.minY < 0 || (!toolbar.isHidden && bg.intersects(toolbar.frame)) {
            bg.origin.y = sel.minY + 4
        }
        NSColor.black.withAlphaComponent(0.75).setFill()
        NSBezierPath(roundedRect: bg, xRadius: 4, yRadius: 4).fill()
        text.draw(at: NSPoint(x: bg.minX + pad, y: bg.minY + pad / 2), withAttributes: attrs)
    }

    // MARK: - Hit testing & cursor

    private func handle(at p: NSPoint, in sel: NSRect) -> SelectionHandle? {
        SelectionHandle.allCases.first {
            let hp = $0.point(in: sel)
            return abs(hp.x - p.x) <= handleHit && abs(hp.y - p.y) <= handleHit
        }
    }

    /// `p` is in view coordinates; annotations live in selection-local space.
    private func hitAnnotation(_ p: NSPoint) -> Annotation? {
        guard let sel = selection else { return nil }
        let local = NSPoint(x: p.x - sel.minX, y: p.y - sel.minY)
        return store.items.last { $0.hitTest(local) }
    }

    private func updateCursor(at p: NSPoint) {
        if !toolbar.isHidden && toolbar.frame.contains(p) { NSCursor.arrow.set(); return }
        guard state == .annotating, let sel = selection else {
            (state == .editingText ? NSCursor.arrow : Reticle.cursor).set()
            return
        }
        if tool != nil {
            Reticle.cursor.set()
        } else if let a = selectedAnnotation, annotationHandle(at: p, for: a, origin: sel.origin) != nil {
            NSCursor.crosshair.set()
        } else if hitAnnotation(p) != nil {
            NSCursor.pointingHand.set()
        } else if let h = handle(at: p, in: sel) {
            h.cursor.set()
        } else if sel.contains(p) {
            NSCursor.openHand.set()
        } else {
            Reticle.cursor.set()
        }
    }

    // MARK: - Mouse

    override func mouseMoved(with event: NSEvent) {
        mouse = convert(event.locationInWindow, from: nil)
        mouseInside = true
        updateHover()
        updateCrosshair() // moves the line layers only; no redraw of the screen
        updateCursor(at: mouse)
    }

    override func mouseDown(with event: NSEvent) {
        guard !toolbar.isShowingPressFeedback else { return }
        window?.makeKey()
        if state == .editingText {
            commitText() // clicking outside commits; the click itself is consumed
            return
        }
        window?.makeFirstResponder(self)
        let p = clamp(convert(event.locationInWindow, from: nil))
        mouse = p

        guard state == .annotating, let sel = selection else {
            clickRect = windowRect(at: p)
            beginNewSelection(at: p)
            return
        }

        if event.clickCount == 2 {
            // Double-click re-edits text; otherwise it copies (M0 behavior), except that the text tool
            // keeps treating a double-click on empty space as "start another text".
            if let hit = hitAnnotation(p), hit.kind == .text {
                beginTextEditing(at: NSPoint(x: hit.p0.x + sel.minX, y: hit.p0.y + sel.minY), existing: hit)
                return
            }
            if sel.contains(p), tool != .text {
                // The first click of a marker double-click already dropped a marker: take it back.
                if tool == .marker, let last = store.items.last, last.kind == .marker,
                   hypot(last.p0.x + sel.minX - p.x, last.p0.y + sel.minY - p.y) < 4 {
                    store.undo()
                }
                finish(copy: true)
                return
            }
        }

        if let tool {
            if sel.contains(p) {
                startTool(tool, at: p)
            } else {
                clickRect = windowRect(at: p)
                beginNewSelection(at: p)
            }
            return
        }

        if let selected = selectedAnnotation, let h = annotationHandle(at: p, for: selected, origin: sel.origin) {
            drag = .resizeAnnotation(id: selected.id, handle: h, origin: selected.rect, checkpointed: false)
        } else if let hit = hitAnnotation(p) {
            selectedID = hit.id
            drag = .moveAnnotation(id: hit.id, last: p, checkpointed: false)
            syncToolbar()
        } else if let h = handle(at: p, in: sel) {
            selectedID = nil
            drag = .resize(h, origin: sel)
            syncToolbar()
        } else if sel.contains(p) {
            selectedID = nil
            drag = .moveSelection(origin: sel, from: p)
            syncToolbar()
        } else {
            clickRect = windowRect(at: p)
            beginNewSelection(at: p)
        }
        needsDisplay = true
    }

    private func beginNewSelection(at p: NSPoint) {
        onSelectionStarted?()
        selection = nil
        selectedID = nil
        draft = nil
        store.reset() // annotations belong to the selection they were drawn on
        state = .selecting
        toolbar.isHidden = true
        drag = .newSelection(start: p)
        needsDisplay = true
    }

    private func finishClickSelection() {
        guard let rect = clickRect?.integral.intersection(bounds), !rect.isNull,
              rect.width >= minSize, rect.height >= minSize else { selection = nil; return }
        selection = rect
        enterAnnotating()
    }

    private func startTool(_ tool: AnnotationTool, at p: NSPoint) {
        selectedID = nil
        syncToolbar()
        if tool == .text {
            beginTextEditing(at: p, existing: nil)
            return
        }
        let origin = selection?.origin ?? .zero
        let local = NSPoint(x: p.x - origin.x, y: p.y - origin.y)
        var a = Annotation(
            kind: tool,
            colorIndex: AnnotationSession.colorIndex,
            widthIndex: AnnotationSession.widthIndex,
            p0: local, p1: local
        )
        a.points = [local]
        a.brush = tool == .mosaic && AnnotationSession.mosaicBrush
        if tool == .marker { a.number = store.nextMarkerNumber }
        draft = a
        drag = .drawing
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        var p = clamp(convert(event.locationInWindow, from: nil))
        mouse = p
        let shift = event.modifierFlags.contains(.shift)
        switch drag {
        case .none:
            return
        case .newSelection(let start):
            if shift { p = squared(from: start, to: p, limit: bounds) }
            if hypot(p.x - start.x, p.y - start.y) >= 3 {
                hoverRect = nil
                hideHint()
            }
            selection = NSRect(
                x: min(start.x, p.x), y: min(start.y, p.y),
                width: abs(p.x - start.x), height: abs(p.y - start.y)
            ).integral
        case .moveSelection(let origin, let from):
            let x = min(max((origin.minX + p.x - from.x).rounded(), 0), bounds.width - origin.width)
            let y = min(max((origin.minY + p.y - from.y).rounded(), 0), bounds.height - origin.height)
            selection = NSRect(x: x, y: y, width: origin.width, height: origin.height)
            layoutToolbar()
        case .resize(let handle, let origin):
            let rounded = NSPoint(x: p.x.rounded(), y: p.y.rounded())
            let r = handle.resized(origin, to: rounded)
            if r.width >= minSize, r.height >= minSize {
                selection = r
                layoutToolbar()
            }
        case .drawing:
            guard var d = draft, let sel = selection else { return }
            let q = NSPoint(
                x: min(max(p.x, sel.minX), sel.maxX) - sel.minX,
                y: min(max(p.y, sel.minY), sel.maxY) - sel.minY
            )
            if d.kind == .pen || d.brush {
                if let last = d.points.last, hypot(last.x - q.x, last.y - q.y) < 1 { return }
                d.points.append(q)
            } else if d.kind == .marker {
                d.p0 = q; d.p1 = q
            } else if shift, d.kind == .arrow {
                let local = NSRect(x: 0, y: 0, width: sel.width, height: sel.height)
                d.p1 = snapped(from: d.p0, to: q, limit: local)
            } else if shift, d.kind == .rectangle || d.kind == .ellipse || d.kind == .mosaic {
                let local = NSRect(x: 0, y: 0, width: sel.width, height: sel.height)
                d.p1 = squared(from: d.p0, to: q, limit: local)
            } else {
                d.p1 = q
            }
            draft = d
        case .moveAnnotation(let id, let last, let checkpointed):
            let dx = p.x - last.x, dy = p.y - last.y
            if !checkpointed {
                guard dx != 0 || dy != 0 else { return }
                store.checkpoint()
            }
            store.update(id: id) { $0.translate(dx: dx, dy: dy) }
            drag = .moveAnnotation(id: id, last: p, checkpointed: true)
            toolbar.canUndo = store.canUndo
            toolbar.canRedo = store.canRedo
        case .resizeAnnotation(let id, let handle, let origin, let checkpointed):
            guard let sel = selection else { return }
            if !checkpointed { store.checkpoint() }
            var local = NSPoint(x: p.x - sel.minX, y: p.y - sel.minY)
            switch handle {
            case .corner(let h):
                let r = h.resized(origin, to: local)
                store.update(id: id) { $0.p0 = r.origin; $0.p1 = CGPoint(x: r.maxX, y: r.maxY) }
            case .arrowStart, .arrowEnd:
                let isStart: Bool
                if case .arrowStart = handle { isStart = true } else { isStart = false }
                if shift, let a = selectedAnnotation {
                    let fixed = isStart ? a.p1 : a.p0
                    local = snapped(from: fixed, to: local, limit: NSRect(x: -10_000, y: -10_000, width: 20_000, height: 20_000))
                }
                store.update(id: id) { if isStart { $0.p0 = local } else { $0.p1 = local } }
            }
            drag = .resizeAnnotation(id: id, handle: handle, origin: origin, checkpointed: true)
            toolbar.canUndo = store.canUndo
            toolbar.canRedo = store.canRedo
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        let finished = drag
        drag = .none
        switch finished {
        case .newSelection:
            if let sel = selection, sel.width >= minSize, sel.height >= minSize {
                enterAnnotating()
            } else {
                finishClickSelection() // a click without dragging picks the hovered window / screen
            }
            clickRect = nil
        case .drawing:
            commitDraft()
        default:
            break
        }
        needsDisplay = true
        updateCursor(at: convert(event.locationInWindow, from: nil))
    }

    private func enterAnnotating() {
        state = .annotating
        hoverRect = nil
        hideHint()
        // Pre-render the pixelated copy once; mosaic objects only reveal it through a mask.
        if mosaicImage == nil {
            let scale = CGFloat(snapshot.image.width) / max(1, bounds.width)
            mosaicImage = AnnotationRenderer.makePixelated(snapshot.image, block: max(4, Int((8 * scale).rounded())))
        }
        window?.makeFirstResponder(self)
        syncToolbar()
    }

    private func commitDraft() {
        guard let d = draft else { return }
        draft = nil
        let valid: Bool
        switch d.kind {
        case .mosaic where d.brush: valid = d.points.count >= 2
        case .rectangle, .ellipse, .mosaic: valid = d.rect.width >= 3 && d.rect.height >= 3
        case .arrow: valid = hypot(d.p1.x - d.p0.x, d.p1.y - d.p0.y) >= 4
        case .pen: valid = d.points.count >= 2
        case .marker, .text: valid = true
        }
        if valid { store.append(d) }
        syncToolbar()
    }

    override func rightMouseDown(with event: NSEvent) {
        guard !toolbar.isShowingPressFeedback else { return }
        if state == .editingText { commitText(); return }
        // Right click: drop the selection, or cancel when there is none.
        if selection != nil { clearSelection() } else { onFinish?(.cancel) }
    }

    // MARK: - Text editing

    private func beginTextEditing(at clickPoint: NSPoint, existing: Annotation?) {
        // Wrap at the selection's right edge; a new text near that edge is nudged left to keep a usable width.
        let minWrap: CGFloat = 40
        let selRight = selection?.maxX ?? bounds.maxX
        var point = clickPoint
        if existing == nil { point.x = min(point.x, max(selection?.minX ?? 0, selRight - minWrap)) }
        wrapWidth = existing.map { $0.wrapWidth } ?? max(minWrap, selRight - point.x)
        editingOriginal = existing
        editingColorIndex = existing?.colorIndex ?? AnnotationSession.colorIndex
        editingWidthIndex = existing?.widthIndex ?? AnnotationSession.widthIndex
        let font = NSFont.systemFont(ofSize: AnnotationPalette.fontSizes[editingWidthIndex], weight: .medium)

        let tv = AnnotationTextView(frame: NSRect(origin: point, size: NSSize(width: wrapWidth, height: Annotation.lineHeight(of: font))))
        tv.font = font
        tv.textColor = AnnotationPalette.colors[editingColorIndex]
        tv.insertionPointColor = AnnotationPalette.colors[editingColorIndex]
        tv.drawsBackground = false
        tv.isRichText = false
        tv.allowsUndo = true
        tv.textContainerInset = .zero
        tv.textContainer?.lineFragmentPadding = 0
        tv.isHorizontallyResizable = false
        tv.isVerticallyResizable = true
        tv.textContainer?.widthTracksTextView = false
        tv.textContainer?.containerSize = NSSize(width: wrapWidth, height: 100_000)
        tv.wantsLayer = true
        tv.layer?.borderWidth = 1
        tv.layer?.borderColor = NSColor.systemBlue.withAlphaComponent(0.8).cgColor
        tv.string = existing?.text ?? ""
        tv.onCommit = { [weak self] in self?.commitText() }
        tv.onChange = { [weak self] in self?.fitTextView() }

        textView = tv
        state = .editingText
        selectedID = nil
        addSubview(tv)
        fitTextView()
        window?.makeFirstResponder(tv)
        tv.setSelectedRange(NSRange(location: (tv.string as NSString).length, length: 0))
        syncToolbar()
        needsDisplay = true
    }

    private func fitTextView() {
        guard let tv = textView, let font = tv.font else { return }
        let size = Annotation.measure(tv.string, font: font, wrapWidth: wrapWidth)
        tv.setFrameSize(NSSize(width: wrapWidth, height: size.height))
    }

    /// Commits the inline text (Esc, click outside, toolbar action). Empty text is dropped.
    private func commitText() {
        guard state == .editingText, let tv = textView else { return }
        let text = tv.string.trimmingCharacters(in: .whitespacesAndNewlines)
        let selOrigin = selection?.origin ?? .zero
        let origin = NSPoint(x: tv.frame.origin.x - selOrigin.x, y: tv.frame.origin.y - selOrigin.y)
        let original = editingOriginal

        window?.makeFirstResponder(self)
        tv.removeFromSuperview()
        textView = nil
        editingOriginal = nil
        state = .annotating

        if !text.isEmpty {
            var a = original ?? Annotation(kind: .text, colorIndex: editingColorIndex, widthIndex: editingWidthIndex, p0: origin, p1: origin)
            a.text = text
            a.wrapWidth = wrapWidth
            if let original {
                if original.text != text {
                    store.checkpoint()
                    store.update(id: original.id) { $0.text = text }
                }
            } else {
                store.append(a)
            }
        } else if let original {
            store.remove(id: original.id)
        }
        syncToolbar()
        needsDisplay = true
    }

    private func discardTextEditor() {
        textView?.removeFromSuperview()
        textView = nil
        editingOriginal = nil
    }

    // MARK: - Keyboard

    override func keyDown(with event: NSEvent) {
        guard !toolbar.isShowingPressFeedback else { return }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let cmd = flags.contains(.command)
        let shift = flags.contains(.shift)
        let key = event.charactersIgnoringModifiers?.lowercased()

        switch (event.keyCode, cmd, key) {
        case (53, _, _): // Esc
            if state == .editingText { commitText() }
            else if state == .annotating { toolbar.press(.cancel) }
            else { onFinish?(.cancel) }
        case (36, _, _), (76, _, _), (_, true, "c"): // Return, Enter, ⌘C
            pressFinish(copy: true)
        case (_, true, "s"):
            pressFinish(copy: false)
        case (_, true, "z"):
            if state == .annotating { shift ? redo() : undo() }
        case (51, _, _), (117, _, _): // Backspace, forward delete
            if state == .annotating { deleteSelectedAnnotation() }
        case (123, _, _), (124, _, _), (125, _, _), (126, _, _):
            let step: CGFloat = shift ? 10 : 1
            switch event.keyCode {
            case 123: nudge(dx: -step, dy: 0)
            case 124: nudge(dx: step, dy: 0)
            case 125: nudge(dx: 0, dy: step)
            default: nudge(dx: 0, dy: -step)
            }
        default:
            if state == .annotating, flags.intersection([.command, .control, .option]).isEmpty,
               let t = AnnotationTool(key: key) {
                setTool(t)
            } else {
                super.keyDown(with: event)
            }
        }
    }

    /// Arrow keys: nudge the selected annotation, or else the selection itself.
    private func nudge(dx: CGFloat, dy: CGFloat) {
        guard state == .annotating, var sel = selection else { return }
        if let id = selectedID {
            store.checkpoint()
            store.update(id: id) { $0.translate(dx: dx, dy: dy) }
            syncToolbar()
        } else {
            sel.origin.x = min(max(sel.origin.x + dx, 0), bounds.width - sel.width)
            sel.origin.y = min(max(sel.origin.y + dy, 0), bounds.height - sel.height)
            selection = sel
            layoutToolbar()
        }
        needsDisplay = true
    }

    // MARK: - Output

    /// The capture is back on screen after a save that did not happen: let the toolbar take input again.
    func resetFinishFeedback() { toolbar.clearPress() }

    /// Keyboard copy / save: goes through the toolbar button so it flashes like a click would.
    private func pressFinish(copy: Bool) {
        commitText()
        guard state == .annotating, !toolbar.isHidden else { return finish(copy: copy) }
        toolbar.press(copy ? .copy : .save)
    }

    private func finish(copy: Bool) {
        commitText()
        guard state == .annotating, let sel = selection,
              let image = AnnotationRenderer.export(
                base: snapshot.image, selection: sel, canvas: bounds, items: store.items, mosaic: mosaicImage
              ) else {
            toolbar.clearPress()
            NSSound.beep()
            return
        }
        onFinish?(copy ? .copy(image) : .save(image))
    }

    /// Selection in view points → rect in the snapshot's pixel space.
    private func pixelRect(for sel: NSRect) -> CGRect {
        let sx = CGFloat(snapshot.image.width) / bounds.width
        let sy = CGFloat(snapshot.image.height) / bounds.height
        return CGRect(x: sel.minX * sx, y: sel.minY * sy, width: sel.width * sx, height: sel.height * sy).integral
    }

    private func clamp(_ p: NSPoint) -> NSPoint {
        NSPoint(x: min(max(p.x, 0), bounds.width), y: min(max(p.y, 0), bounds.height))
    }
}
