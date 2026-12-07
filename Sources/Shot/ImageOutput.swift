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

    private static let lastDirectoryKey = "save.lastDirectory"

    /// Last folder used in the save panel; the Desktop until the user picks another.
    private static var lastDirectory: URL {
        let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
        guard let path = UserDefaults.standard.string(forKey: lastDirectoryKey) else { return desktop }
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue
            ? URL(fileURLWithPath: path, isDirectory: true) : desktop
    }

    static func defaultFileName(for date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return "Shot \(formatter.string(from: date)).png"
    }

    /// Asks where to save (png or jpg). On success the file is written and the image is also copied.
    /// Returns false when the user cancels or the write fails, so the caller can resume annotating.
    /// The caller must have hidden the screen-saver-level overlays, or the panel would open underneath.
    static func saveWithPanel(_ image: NSImage) -> Bool {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png, .jpeg]
        panel.nameFieldStringValue = defaultFileName()
        panel.directoryURL = lastDirectory
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return false }

        UserDefaults.standard.set(url.deletingLastPathComponent().path, forKey: lastDirectoryKey)
        let isJPEG = ["jpg", "jpeg"].contains(url.pathExtension.lowercased())
        guard let data = isJPEG ? jpegData(image) : pngData(image) else { return false }
        do {
            try data.write(to: url)
            copyToPasteboard(image) // also copy, so the shot can be pasted right away
            return true
        } catch {
            NSLog("Shot: save failed: \(error)")
            let alert = NSAlert(error: error)
            alert.runModal()
            return false
        }
    }

    private static func jpegData(_ image: NSImage) -> Data? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let rep = NSBitmapImageRep(cgImage: cg)
        rep.size = image.size
        return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.92])
    }

    private static func pngData(_ image: NSImage) -> Data? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let rep = NSBitmapImageRep(cgImage: cg)
        rep.size = image.size // keeps 144 dpi metadata on Retina
        return rep.representation(using: .png, properties: [:])
    }
}
