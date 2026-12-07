import AppKit

/// Runs one capture session: freeze all screens, let the user select a region, then copy / save.
@MainActor
final class CaptureCoordinator {
    private var overlays: [OverlayWindow] = []
    /// Panels of the last capture that are still fading out.
    private var fading: [OverlayWindow] = []
    private var isCapturing = false

    func begin() {
        guard !isCapturing else { return }
        isCapturing = true
        // A new capture right after the last one: don't let the fading panels end up in the snapshot.
        fading.forEach { $0.orderOut(nil) }
        fading.removeAll()

        // Window list first, in one system call, before anything of ours is on screen.
        let windowFrames = WindowList.onScreenFrames()
        Task { @MainActor in
            do {
                let start = Date()
                let snapshots = try await ScreenCapturer.snapshotAllDisplays()
                NSLog("Pinora: captured %d display(s) in %.0f ms", snapshots.count, Date().timeIntervalSince(start) * 1000)
                showOverlays(for: snapshots, windowFrames: windowFrames)
            } catch {
                NSLog("Pinora: capture failed: \(error)")
                isCapturing = false
                Permissions.showOnboarding()
            }
        }
    }

    private func showOverlays(for snapshots: [DisplaySnapshot], windowFrames: [CGRect]) {
        // One panel per display: far more reliable than a single window spanning screens.
        overlays = snapshots.map { snapshot in
            let window = OverlayWindow(snapshot: snapshot)
            if let id = snapshot.screen.displayID {
                // Cache this screen's window rects once; hover hit-testing then never leaves memory.
                window.overlayView.windowRects = WindowList.viewRects(for: windowFrames, screenBounds: CGDisplayBounds(id))
            }
            window.overlayView.onFinish = { [weak self] result in
                self?.finish(result)
            }
            window.overlayView.onSelectionStarted = { [weak self, weak window] in
                // Only one screen holds a selection at a time.
                self?.overlays.filter { $0 !== window }.forEach { $0.overlayView.clearSelection() }
            }
            return window
        }

        // Order the panels front first (their content is already in place), then activate, so the app
        // switch can never show anything before the frozen frame is up.
        overlays.forEach { $0.orderFrontRegardless() }
        NSApp.activate(ignoringOtherApps: true)

        // Give key focus to the screen under the mouse, and switch to the crosshair in the same beat.
        let mouse = NSEvent.mouseLocation
        let target = overlays.first { NSMouseInRect(mouse, $0.frame, false) } ?? overlays.first
        target?.makeKey()
        target?.overlayView.activate()
        Reticle.cursor.set()
    }

    /// Starts the fade-out first and does the slow part (encoding, writing) after, so closing feels instant.
    private func finish(_ result: OverlayResult) {
        switch result {
        case .cancel:
            dismiss()
        case .copy(let image):
            ShutterSound.playIfEnabled()
            dismiss()
            ImageOutput.copyToPasteboard(image)
        case .save(let image):
            let windows = overlays
            let keyOverlay = windows.first { $0.isKeyWindow }
            let saved: Bool
            if AppSettings.shared.askLocation {
                // Overlays sit at .screenSaver level: hide them at once so the save panel is visible.
                windows.forEach { $0.orderOut(nil) }
                saved = ImageOutput.saveWithPanel(image)
                if saved { dismiss(animated: false) }
            } else {
                dismiss()
                saved = ImageOutput.saveToDefaultFolder(image)
            }
            guard saved else {
                // Cancelled or failed: bring the capture back untouched.
                fading.removeAll { windows.contains($0) }
                overlays = windows
                isCapturing = true
                windows.forEach { $0.restore() }
                NSApp.activate(ignoringOtherApps: true)
                (keyOverlay ?? windows.first)?.makeKey()
                return
            }
            ShutterSound.playIfEnabled()
        }
    }

    private func dismiss(animated: Bool = true) {
        let windows = overlays
        overlays.removeAll()
        isCapturing = false
        guard animated else { return windows.forEach { $0.orderOut(nil) } }
        fading += windows
        for window in windows {
            window.fadeOut { [weak self, weak window] in
                self?.fading.removeAll { $0 === window }
            }
        }
    }
}

/// The system screenshot sound, played when a capture is completed (copied or saved).
@MainActor
enum ShutterSound {
    private static let sound: NSSound? = {
        let dir = "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/"
        for name in ["Screen Capture.aif", "Shutter.aif"] {
            if let s = NSSound(contentsOfFile: dir + name, byReference: true) { return s }
        }
        return NSSound(named: "Pop")
    }()

    static func playIfEnabled() {
        guard AppSettings.shared.shutterSound else { return }
        sound?.stop()
        sound?.play()
    }
}
