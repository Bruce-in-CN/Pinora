import AppKit
@preconcurrency import ScreenCaptureKit

/// A frozen image of one display, at native pixel resolution.
struct DisplaySnapshot {
    let screen: NSScreen
    let image: CGImage
}

enum CaptureError: Error {
    case noDisplays
}

/// Grabs every display once with `SCScreenshotManager` (macOS 14+).
enum ScreenCapturer {
    @MainActor
    static func snapshotAllDisplays() async throws -> [DisplaySnapshot] {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let ownApp = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }

        var results: [DisplaySnapshot] = []
        for screen in NSScreen.screens {
            guard let displayID = screen.displayID,
                  let display = content.displays.first(where: { $0.displayID == displayID }) else { continue }

            let filter = SCContentFilter(display: display, excludingApplications: ownApp, exceptingWindows: [])
            let config = SCStreamConfiguration()
            // Native pixel size straight from the filter (Apple's recommended way). This stays right on scaled
            // "looks like" modes, where it is the framebuffer size, i.e. points × pointPixelScale.
            let scale = filter.pointPixelScale > 0 ? CGFloat(filter.pointPixelScale) : screen.backingScaleFactor
            let rect = filter.contentRect.isEmpty
                ? CGRect(x: 0, y: 0, width: display.width, height: display.height)
                : filter.contentRect
            config.width = Int((rect.width * scale).rounded())
            config.height = Int((rect.height * scale).rounded())
            config.showsCursor = false
            // The default pixel format is video-range 4:2:0; ask for plain BGRA so nothing is chroma-subsampled
            // or range-compressed. The color space stays at its default, which is the display's own profile
            // (verified), so the frozen frame is already tagged to match the live screen.
            config.pixelFormat = kCVPixelFormatType_32BGRA
            config.captureResolution = .best

            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            let expectedW = Int((screen.frame.width * screen.backingScaleFactor).rounded())
            let expectedH = Int((screen.frame.height * screen.backingScaleFactor).rounded())
            if image.width != expectedW || image.height != expectedH {
                NSLog("Pinora: snapshot %dx%d px differs from screen %.0fx%.0f pt × %.1f (= %dx%d); the overlay maps by ratio",
                      image.width, image.height, screen.frame.width, screen.frame.height,
                      screen.backingScaleFactor, expectedW, expectedH)
            }
            results.append(DisplaySnapshot(screen: screen, image: image))
        }

        if results.isEmpty { throw CaptureError.noDisplays }
        return results
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber).map { CGDirectDisplayID($0.uint32Value) }
    }
}
