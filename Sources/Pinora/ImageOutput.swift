import AppKit
import UniformTypeIdentifiers

@MainActor
enum ImageOutput {
    static func copyToPasteboard(_ image: NSImage) {
        let pb = NSPasteboard.general
        pb.clearContents()
        if let png = pngData(image) {
            pb.setData(png, forType: .png)
        }
        pb.writeObjects([image])
    }

    /// Default file name for the chosen format, from the file-name template.
    static func defaultFileName(for date: Date = Date()) -> String {
        let settings = AppSettings.shared
        return "\(settings.fileName(for: date)).\(settings.format.fileExtension)"
    }

    /// Asks where to save (png or jpg). On success the file is written and the image is also copied.
    /// Returns false when the user cancels or the write fails, so the caller can resume annotating.
    /// The caller must have hidden the screen-saver-level overlays, or the panel would open underneath.
    static func saveWithPanel(_ image: NSImage) -> Bool {
        let settings = AppSettings.shared
        let panel = NSSavePanel()
        // The chosen default format first, so a name typed without an extension gets that format.
        panel.allowedContentTypes = settings.format == .png ? [.png, .jpeg] : [.jpeg, .png]
        panel.nameFieldStringValue = defaultFileName()
        panel.directoryURL = settings.saveFolder
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return false }

        settings.saveFolderPath = url.deletingLastPathComponent().path // the panel remembers the folder it was used in
        return write(image, to: url)
    }

    /// "Ask for location" is off: write straight to the default folder under a unique, templated name.
    static func saveToDefaultFolder(_ image: NSImage) -> Bool {
        let settings = AppSettings.shared
        let folder = settings.saveFolder
        let base = settings.fileName()
        let ext = settings.format.fileExtension
        var url = folder.appendingPathComponent("\(base).\(ext)")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(base) \(n).\(ext)")
            n += 1
        }
        return write(image, to: url)
    }

    /// Encodes by extension (jpg/jpeg → JPEG at the configured quality, else PNG), writes, then also copies.
    private static func write(_ image: NSImage, to url: URL) -> Bool {
        let isJPEG = ["jpg", "jpeg"].contains(url.pathExtension.lowercased())
        guard let data = isJPEG ? jpegData(image) : pngData(image) else { return false }
        do {
            try data.write(to: url)
            copyToPasteboard(image) // also copy, so the shot can be pasted right away
            return true
        } catch {
            NSLog("Pinora: save failed: \(error)")
            NSAlert(error: error).runModal()
            return false
        }
    }

    private static func jpegData(_ image: NSImage) -> Data? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let rep = NSBitmapImageRep(cgImage: cg)
        rep.size = image.size
        return rep.representation(using: .jpeg, properties: [.compressionFactor: AppSettings.shared.jpegQuality])
    }

    private static func pngData(_ image: NSImage) -> Data? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let rep = NSBitmapImageRep(cgImage: cg)
        rep.size = image.size // keeps 144 dpi metadata on Retina
        return rep.representation(using: .png, properties: [:])
    }
}
