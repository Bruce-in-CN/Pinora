import AppKit

/// Borderless inline text editor that sits on top of the overlay while the user types a text annotation.
@MainActor
final class AnnotationTextView: NSTextView {
    var onCommit: (() -> Void)?
    var onChange: (() -> Void)?

    override func cancelOperation(_ sender: Any?) {
        onCommit?() // Esc commits the text; it must not cancel the capture.
    }

    override func didChangeText() {
        super.didChangeText()
        onChange?()
    }

    /// The app has no Edit menu, so route the standard editing shortcuts here.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection(.deviceIndependentFlagsMask).contains(.command) else {
            return super.performKeyEquivalent(with: event)
        }
        let shift = event.modifierFlags.contains(.shift)
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "\r": onCommit?(); return true
        case "c": copy(nil); return true
        case "x": cut(nil); return true
        case "v": paste(nil); return true
        case "a": selectAll(nil); return true
        case "z":
            if shift { undoManager?.redo() } else { undoManager?.undo() }
            return true
        default: return super.performKeyEquivalent(with: event)
        }
    }
}
