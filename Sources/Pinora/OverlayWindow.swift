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
        isOpaque = true
        backgroundColor = .black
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
}
