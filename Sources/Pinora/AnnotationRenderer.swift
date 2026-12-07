import AppKit

/// Draws annotations and composites them onto the cropped snapshot.
/// Everything draws in a flipped space (origin top-left, units = overlay points).
@MainActor
enum AnnotationRenderer {
    /// Draws into `NSGraphicsContext.current`, which must be flipped.
    static func draw(_ items: [Annotation], mosaic: CGImage?, canvas: CGRect, hiding hiddenID: UUID? = nil) {
        for item in items where item.id != hiddenID {
            draw(item, mosaic: mosaic, canvas: canvas)
        }
    }

    static func draw(_ a: Annotation, mosaic: CGImage?, canvas: CGRect) {
        guard let cg = NSGraphicsContext.current?.cgContext else { return }
        let color = a.color
        switch a.kind {
        case .rectangle:
            let path = NSBezierPath(rect: a.rect)
            path.lineWidth = a.lineWidth
            path.lineJoinStyle = .round
            color.setStroke()
            path.stroke()

        case .ellipse:
            let path = NSBezierPath(ovalIn: a.rect)
            path.lineWidth = a.lineWidth
            color.setStroke()
            path.stroke()

        case .arrow:
            drawArrow(a)

        case .pen:
            guard let first = a.points.first else { return }
            color.setStroke()
            if a.points.count == 1 {
                color.setFill()
                let r = a.lineWidth / 2
                NSBezierPath(ovalIn: CGRect(x: first.x - r, y: first.y - r, width: r * 2, height: r * 2)).fill()
                return
            }
            let path = NSBezierPath()
            path.move(to: first)
            a.points.dropFirst().forEach { path.line(to: $0) }
            path.lineWidth = a.lineWidth
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            path.stroke()

        case .text:
            let size = a.textSize
            let width = a.wrapWidth > 0 ? a.wrapWidth : size.width + 1
            NSAttributedString(
                string: Annotation.layoutString(a.text),
                attributes: [.font: a.font, .foregroundColor: color]
            ).draw(with: CGRect(x: a.p0.x, y: a.p0.y, width: width, height: size.height), options: Annotation.textLayoutOptions)

        case .mosaic:
            guard let mosaic else { return }
            // Reveal the pre-pixelated screen through the rect; nothing is recomputed while dragging.
            cg.saveGState()
            if a.brush {
                let path = CGMutablePath()
                if let first = a.points.first {
                    path.move(to: first)
                    a.points.dropFirst().forEach { path.addLine(to: $0) }
                    if a.points.count == 1 { path.addLine(to: CGPoint(x: first.x + 0.01, y: first.y)) }
                }
                cg.addPath(path.copy(strokingWithWidth: a.brushDiameter, lineCap: .round, lineJoin: .round, miterLimit: 1))
                cg.clip()
            } else {
                cg.clip(to: a.rect)
            }
            cg.translateBy(x: canvas.minX, y: canvas.maxY)
            cg.scaleBy(x: 1, y: -1)
            cg.interpolationQuality = .none
            cg.draw(mosaic, in: CGRect(x: 0, y: 0, width: canvas.width, height: canvas.height))
            cg.restoreGState()

        case .marker:
            let r = a.bounds
            color.setFill()
            NSBezierPath(ovalIn: r).fill()
            let label = "\(a.number)" as NSString
            let rgb = color.usingColorSpace(.sRGB)
            let luminance = 0.299 * (rgb?.redComponent ?? 0) + 0.587 * (rgb?.greenComponent ?? 0) + 0.114 * (rgb?.blueComponent ?? 0)
            let textColor: NSColor = luminance > 0.6 ? .black : .white
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: r.width * 0.55, weight: .bold),
                .foregroundColor: textColor,
            ]
            let size = label.size(withAttributes: attrs)
            label.draw(at: CGPoint(x: r.midX - size.width / 2, y: r.midY - size.height / 2), withAttributes: attrs)
        }
    }

    private static func drawArrow(_ a: Annotation) {
        let dx = a.p1.x - a.p0.x, dy = a.p1.y - a.p0.y
        let length = hypot(dx, dy)
        guard length > 1 else { return }
        let ux = dx / length, uy = dy / length
        let headLength = min(length, 10 + a.lineWidth * 3)
        let headWidth = headLength * 0.85
        let base = CGPoint(x: a.p1.x - ux * headLength, y: a.p1.y - uy * headLength)

        let shaft = NSBezierPath()
        shaft.move(to: a.p0)
        shaft.line(to: CGPoint(x: base.x + ux * headLength * 0.3, y: base.y + uy * headLength * 0.3))
        shaft.lineWidth = a.lineWidth
        shaft.lineCapStyle = .round
        a.color.setStroke()
        shaft.stroke()

        let head = NSBezierPath()
        head.move(to: a.p1)
        head.line(to: CGPoint(x: base.x - uy * headWidth / 2, y: base.y + ux * headWidth / 2))
        head.line(to: CGPoint(x: base.x + uy * headWidth / 2, y: base.y - ux * headWidth / 2))
        head.close()
        a.color.setFill()
        head.fill()
    }

    // MARK: - Mosaic source

    /// Small averaged copy of the snapshot. Drawing it back up with no interpolation gives crisp blocks.
    static func makePixelated(_ image: CGImage, block: Int) -> CGImage? {
        let w = max(1, image.width / max(1, block))
        let h = max(1, image.height / max(1, block))
        let spaces = [image.colorSpace, CGColorSpace(name: CGColorSpace.sRGB)].compactMap { $0 }
        for space in spaces {
            guard let ctx = CGContext(
                data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            ) else { continue }
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return ctx.makeImage()
        }
        return nil
    }

    // MARK: - Export

    /// Crops `base` to the selection and draws the annotations at the snapshot's native pixel density.
    /// `canvas` is the overlay's bounds in points; the snapshot covers exactly that area.
    /// Annotations are in selection-local coordinates (origin = selection's top-left).
    static func export(base: CGImage, selection: CGRect, canvas: CGRect, items: [Annotation], mosaic: CGImage?) -> NSImage? {
        let sx = CGFloat(base.width) / canvas.width
        let sy = CGFloat(base.height) / canvas.height
        let wanted = CGRect(x: selection.minX * sx, y: selection.minY * sy, width: selection.width * sx, height: selection.height * sy).integral
        let pixelRect = wanted.intersection(CGRect(x: 0, y: 0, width: base.width, height: base.height))
        guard !pixelRect.isNull, pixelRect.width >= 1, pixelRect.height >= 1,
              let crop = base.cropping(to: pixelRect) else { return nil }

        let w = crop.width, h = crop.height
        let space = base.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let cg = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info)
            ?? CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info)
        else { return nil }

        cg.interpolationQuality = .none
        cg.draw(crop, in: CGRect(x: 0, y: 0, width: w, height: h))

        // View points (top-left origin) → bitmap pixels (bottom-left origin).
        cg.translateBy(x: -pixelRect.minX, y: CGFloat(h) + pixelRect.minY)
        cg.scaleBy(x: sx, y: -sy)

        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
        cg.interpolationQuality = .high
        cg.translateBy(x: selection.minX, y: selection.minY)
        draw(items, mosaic: mosaic, canvas: canvas.offsetBy(dx: -selection.minX, dy: -selection.minY))
        NSGraphicsContext.current = previous

        guard let out = cg.makeImage() else { return nil }
        return NSImage(cgImage: out, size: selection.size)
    }
}
