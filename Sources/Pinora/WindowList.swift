import AppKit
import CoreGraphics

/// On-screen app windows for click-to-select, collected once per capture.
enum WindowList {
    /// Smallest window (in points, after clipping to its screen) worth offering.
    static let minimumSize = CGSize(width: 60, height: 40)

    /// Normal app windows (layer 0), front to back, as global CG frames: points, origin at the top-left of the
    /// primary display, y down (so displays left of / above the primary have negative coordinates).
    /// Pinora's own windows, the desktop and wallpaper are left out. The menu bar and Dock are skipped.
    static func onScreenFrames() -> [CGRect] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return [] }
        let ownPID = ProcessInfo.processInfo.processIdentifier

        var frames: [CGRect] = []
        for window in list { // already ordered front to back
            guard (window[kCGWindowLayer as String] as? Int) == 0,
                  (window[kCGWindowOwnerPID as String] as? Int32) != ownPID,
                  ((window[kCGWindowAlpha as String] as? Double) ?? 1) > 0.05,
                  let boundsDict = window[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
                  frame.width >= minimumSize.width, frame.height >= minimumSize.height else { continue }
            frames.append(frame)
        }
        return frames
    }

    /// Global CG frames → one screen's view coordinates (top-left origin, points), clipped to the screen.
    /// `screenBounds` is that screen's `CGDisplayBounds` (same global space as the frames).
    static func viewRects(for frames: [CGRect], screenBounds: CGRect) -> [CGRect] {
        let local = CGRect(origin: .zero, size: screenBounds.size)
        return frames.compactMap { frame in
            let clipped = frame.offsetBy(dx: -screenBounds.minX, dy: -screenBounds.minY).intersection(local)
            guard !clipped.isNull, clipped.width >= minimumSize.width, clipped.height >= minimumSize.height else { return nil }
            return clipped
        }
    }
}
