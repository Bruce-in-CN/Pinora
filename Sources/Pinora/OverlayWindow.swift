import AppKit

/// The frozen screenshot as a layer's contents: shown the moment the panel is ordered front,
/// mapped 1:1 onto backing pixels, with no resampling and no draw pass in between.
final class FrozenImageView: NSView {
    init(snapshot: DisplaySnapshot) {
        super.init(frame: .zero)
        wantsLayer = true
        guard let layer else { return }
        layer.contents = snapshot.image
        layer.contentsGravity = .resize
        layer.contentsScale = snapshot.screen.backingScaleFactor
        layer.magnificationFilter = .nearest
        layer.minificationFilter = .nearest
        layer.isOpaque = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    // Keep AppKit from replacing layer.contents with its own (empty) draw output.
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {}
}

/// Borderless, non-activating panel covering one screen, above full-screen apps and the menu bar.
final class OverlayWindow: NSPanel {
    let overlayView: OverlayView

    init(snapshot: DisplaySnapshot) {
        overlayView = OverlayView(snapshot: snapshot)
        super.init(
            contentRect: snapshot.screen.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        setFrame(snapshot.screen.frame, display: false)
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        // Not opaque, so the fade-out can reveal the screen; the frozen image covers every pixel anyway.
        // (Switching this at fade time would need a redraw while the main thread is busy writing the image.)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isMovable = false
        acceptsMouseMovedEvents = true
        animationBehavior = .none
        // Same color space as the display, so the window server does no extra conversion.
        if let space = snapshot.screen.colorSpace { colorSpace = space }

        let size = snapshot.screen.frame.size
        let container = NSView(frame: NSRect(origin: .zero, size: size))
        container.wantsLayer = true // the fade-out animates this layer
        container.autoresizesSubviews = true
        let frozen = FrozenImageView(snapshot: snapshot)
        for view in [frozen, overlayView] {
            view.frame = container.bounds
            view.autoresizingMask = [.width, .height]
            container.addSubview(view)
        }
        contentView = container
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    private var fadeGeneration = 0

    /// Fades the whole panel out, then orders it out. The animation runs in the render server, so it stays
    /// smooth while the main thread encodes and writes the image. Clicks pass through from the first frame.
    func fadeOut(delay: CFTimeInterval = 0.06, duration: CFTimeInterval = 0.18, completion: @escaping () -> Void) {
        guard let layer = contentView?.layer else {
            orderOut(nil)
            return completion()
        }
        fadeGeneration += 1
        let generation = fadeGeneration
        ignoresMouseEvents = true

        CATransaction.begin()
        CATransaction.setCompletionBlock { [self] in
            guard fadeGeneration == generation else { return } // restored meanwhile
            orderOut(nil)
            completion()
        }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        fade.beginTime = CACurrentMediaTime() + delay
        fade.duration = duration
        fade.fillMode = .backwards // hold full opacity during the delay, while the button pops
        fade.timingFunction = CAMediaTimingFunction(name: .easeIn)
        layer.add(fade, forKey: "fadeOut")
        layer.opacity = 0
        CATransaction.commit()
        CATransaction.flush() // on screen now, before the caller starts encoding
    }

    /// Undoes `fadeOut` (or a plain order-out) and puts the capture back, ready for input.
    func restore() {
        fadeGeneration += 1
        if let layer = contentView?.layer {
            layer.removeAnimation(forKey: "fadeOut")
            layer.opacity = 1
        }
        ignoresMouseEvents = false
        overlayView.resetFinishFeedback()
        orderFrontRegardless()
    }
}
