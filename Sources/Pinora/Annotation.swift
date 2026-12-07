import AppKit

enum AnnotationTool: CaseIterable {
    case rectangle, ellipse, arrow, pen, text, mosaic, marker

    var key: String {
        switch self {
        case .rectangle: "r"
        case .ellipse: "o"
        case .arrow: "a"
        case .pen: "p"
        case .text: "t"
        case .mosaic: "m"
        case .marker: "n"
        }
    }

    var symbolName: String {
        switch self {
        case .rectangle: "rectangle"
        case .ellipse: "circle"
        case .arrow: "arrow.up.right"
        case .pen: "pencil.tip"
        case .text: "textformat"
        case .mosaic: "squareshape.split.3x3"
        case .marker: "1.circle"
        }
    }

    var title: String {
        switch self {
        case .rectangle: "矩形"
        case .ellipse: "椭圆"
        case .arrow: "箭头"
        case .pen: "画笔"
        case .text: "文字"
        case .mosaic: "马赛克"
        case .marker: "序号"
        }
    }

    /// Whether the color / width presets apply to this tool.
    var usesStyle: Bool { self != .mosaic }

    /// Tools that create their object by dragging, so a double-click can still mean "copy".
    var isDragTool: Bool { self == .rectangle || self == .ellipse || self == .arrow || self == .pen || self == .mosaic }

    init?(key: String?) {
        guard let key, let tool = AnnotationTool.allCases.first(where: { $0.key == key }) else { return nil }
        self = tool
    }
}

/// Presets shared by the toolbar and the renderer.
@MainActor
enum AnnotationPalette {
    static let colors: [NSColor] = [
        NSColor(srgbRed: 1.00, green: 0.23, blue: 0.19, alpha: 1), // red
        NSColor(srgbRed: 1.00, green: 0.80, blue: 0.00, alpha: 1), // yellow
        NSColor(srgbRed: 0.20, green: 0.78, blue: 0.35, alpha: 1), // green
        NSColor(srgbRed: 0.04, green: 0.52, blue: 1.00, alpha: 1), // blue
        NSColor(srgbRed: 0.10, green: 0.10, blue: 0.10, alpha: 1), // black
        NSColor(srgbRed: 1.00, green: 1.00, blue: 1.00, alpha: 1), // white
    ]
    static let lineWidths: [CGFloat] = [2, 4, 7]
    static let fontSizes: [CGFloat] = [16, 22, 32]
    static let markerDiameters: [CGFloat] = [22, 28, 38]
    /// Freehand mosaic brush diameters, one per width preset.
    static let brushDiameters: [CGFloat] = [12, 24, 42]
}

/// Tool, color and width survive between captures for as long as the app runs.
@MainActor
enum AnnotationSession {
    /// Last tool the user picked. Only a toolbar highlight hint: a capture always starts with no tool active.
    static var tool: AnnotationTool?
    /// Mosaic mode: false = rectangle, true = freehand brush.
    static var mosaicBrush = false
    static var colorIndex = 0
    static var widthIndex = 1
}

/// One vector object. Coordinates live in the overlay view's space (points, origin top-left),
/// so they stay put on screen while the selection is moved or resized.
@MainActor
struct Annotation {
    let id = UUID()
    var kind: AnnotationTool
    var colorIndex: Int
    var widthIndex: Int
    var p0: CGPoint
    var p1: CGPoint
    var points: [CGPoint] = []
    var text = ""
    var number = 0
    /// Mosaic only: freehand brush (`points`) instead of a rectangle.
    var brush = false
    /// Text only: width the text wraps at (the selection's right edge at creation time).
    var wrapWidth: CGFloat = 0

    var usesColor: Bool { kind.usesStyle }
    var usesWidth: Bool { kind.usesStyle || brush }

    var color: NSColor { AnnotationPalette.colors[colorIndex] }
    var lineWidth: CGFloat { AnnotationPalette.lineWidths[widthIndex] }
    var font: NSFont { .systemFont(ofSize: AnnotationPalette.fontSizes[widthIndex], weight: .medium) }
    var markerDiameter: CGFloat { AnnotationPalette.markerDiameters[widthIndex] }
    var brushDiameter: CGFloat { AnnotationPalette.brushDiameters[widthIndex] }

    /// Normalized rect spanned by the two anchor points.
    var rect: CGRect {
        CGRect(x: min(p0.x, p1.x), y: min(p0.y, p1.y), width: abs(p1.x - p0.x), height: abs(p1.y - p0.y))
    }

    static func lineHeight(of font: NSFont) -> CGFloat { ceil(font.ascender - font.descender + font.leading) }

    /// Text used for layout: a trailing newline still takes up a line.
    static func layoutString(_ text: String) -> String { text.hasSuffix("\n") ? text + " " : text }

    static let textLayoutOptions: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]

    /// Size of `text` wrapped at `wrapWidth` (0 = no wrapping). The renderer and the inline editor share this.
    static func measure(_ text: String, font: NSFont, wrapWidth: CGFloat) -> CGSize {
        let width = wrapWidth > 0 ? wrapWidth : 100_000
        let r = NSAttributedString(string: layoutString(text), attributes: [.font: font])
            .boundingRect(with: CGSize(width: width, height: 100_000), options: textLayoutOptions)
        return CGSize(width: ceil(r.width), height: max(lineHeight(of: font), ceil(r.height)))
    }

    var textSize: CGSize { Annotation.measure(text, font: font, wrapWidth: wrapWidth) }

    var bounds: CGRect {
        switch kind {
        case .rectangle, .ellipse, .arrow:
            return rect.insetBy(dx: -lineWidth / 2, dy: -lineWidth / 2)
        case .mosaic where !brush:
            return rect
        case .pen, .mosaic:
            guard let first = points.first else { return CGRect(origin: p0, size: .zero) }
            let inset = kind == .mosaic ? brushDiameter / 2 : lineWidth / 2
            var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
            for p in points { minX = min(minX, p.x); maxX = max(maxX, p.x); minY = min(minY, p.y); maxY = max(maxY, p.y) }
            return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY).insetBy(dx: -inset, dy: -inset)
        case .text:
            return CGRect(origin: p0, size: textSize)
        case .marker:
            let d = markerDiameter
            return CGRect(x: p0.x - d / 2, y: p0.y - d / 2, width: d, height: d)
        }
    }

    mutating func translate(dx: CGFloat, dy: CGFloat) {
        p0.x += dx; p0.y += dy
        p1.x += dx; p1.y += dy
        points = points.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }
    }

    func hitTest(_ p: CGPoint, tolerance tol: CGFloat = 5) -> Bool {
        let reach = tol + lineWidth / 2
        switch kind {
        case .rectangle:
            let r = rect
            let outer = r.insetBy(dx: -reach, dy: -reach)
            let inner = r.insetBy(dx: reach, dy: reach)
            return outer.contains(p) && !(inner.width > 0 && inner.height > 0 && inner.contains(p))
        case .ellipse:
            let r = rect
            let a = r.width / 2, b = r.height / 2
            guard a > 1, b > 1 else { return r.insetBy(dx: -reach, dy: -reach).contains(p) }
            let nx = (p.x - r.midX) / a, ny = (p.y - r.midY) / b
            return abs(hypot(nx, ny) - 1) * min(a, b) <= reach
        case .arrow:
            return Annotation.distance(from: p, toSegment: p0, p1) <= reach
        case .pen, .mosaic:
            if kind == .mosaic, !brush { return bounds.insetBy(dx: -tol / 2, dy: -tol / 2).contains(p) }
            let reach = kind == .mosaic ? brushDiameter / 2 + tol / 2 : reach
            if points.count < 2 { return points.first.map { hypot($0.x - p.x, $0.y - p.y) <= reach } ?? false }
            for i in 1..<points.count where Annotation.distance(from: p, toSegment: points[i - 1], points[i]) <= reach {
                return true
            }
            return false
        case .text:
            return bounds.insetBy(dx: -tol / 2, dy: -tol / 2).contains(p)
        case .marker:
            return hypot(p.x - p0.x, p.y - p0.y) <= markerDiameter / 2 + tol / 2
        }
    }

    private static func distance(from p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let lenSq = dx * dx + dy * dy
        guard lenSq > 0 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lenSq))
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }
}

/// The annotation list plus undo / redo history, kept apart from the base image.
@MainActor
final class AnnotationStore {
    private(set) var items: [Annotation] = []
    private var undoStack: [[Annotation]] = []
    private var redoStack: [[Annotation]] = []

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    var nextMarkerNumber: Int {
        (items.filter { $0.kind == .marker }.map(\.number).max() ?? 0) + 1
    }

    func annotation(id: UUID?) -> Annotation? {
        guard let id else { return nil }
        return items.first { $0.id == id }
    }

    /// Records the current state as an undo step. Call once before a batch of edits.
    func checkpoint() {
        undoStack.append(items)
        redoStack.removeAll()
    }

    func append(_ item: Annotation) {
        checkpoint()
        items.append(item)
    }

    func remove(id: UUID) {
        checkpoint()
        items.removeAll { $0.id == id }
    }

    /// In-place edit with no history entry (pair with `checkpoint()`).
    func update(id: UUID, _ change: (inout Annotation) -> Void) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[i])
    }

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(items)
        items = previous
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(items)
        items = next
    }

    func reset() {
        items.removeAll()
        undoStack.removeAll()
        redoStack.removeAll()
    }
}
