#!/usr/bin/env swift
// Generates Pinora's app icon (iconset + icns) and menu bar template icons.
// Usage: swift scripts/make-icon.swift [preview.png]
import AppKit
import CoreGraphics

let root = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().deletingLastPathComponent()
let res = root.appendingPathComponent("Resources")
let iconset = res.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

func makeContext(_ px: Int) -> CGContext {
    CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
              space: CGColorSpace(name: CGColorSpace.sRGB)!,
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}
func png(_ img: CGImage, _ url: URL) {
    let rep = NSBitmapImageRep(cgImage: img)
    try! rep.representation(using: .png, properties: [:])!.write(to: url)
}
func rgb(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> CGColor {
    CGColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: a)
}

/// Four corner brackets inside `rect`.
func brackets(_ c: CGContext, rect: CGRect, arm: CGFloat, lineWidth: CGFloat, color: CGColor) {
    c.saveGState()
    c.setStrokeColor(color); c.setLineWidth(lineWidth)
    c.setLineCap(.round); c.setLineJoin(.round)
    let r = rect, k = lineWidth * 1.2 // small corner rounding
    let pts: [(CGPoint, CGPoint, CGPoint)] = [
        (CGPoint(x: r.minX, y: r.minY + arm), CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.minX + arm, y: r.minY)),
        (CGPoint(x: r.maxX - arm, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.minY + arm)),
        (CGPoint(x: r.maxX, y: r.maxY - arm), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.maxX - arm, y: r.maxY)),
        (CGPoint(x: r.minX + arm, y: r.maxY), CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY - arm)),
    ]
    for (a, corner, b) in pts {
        c.move(to: a); c.addArc(tangent1End: corner, tangent2End: b, radius: k); c.addLine(to: b)
        c.strokePath()
    }
    c.restoreGState()
}

func appIcon(_ px: Int) -> CGImage {
    let c = makeContext(px)
    let s = CGFloat(px) / 1024
    c.scaleBy(x: s, y: s)
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let path = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)

    // Shadow + body fill
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -12), blur: 24, color: rgb(0, 0, 0, 0.30))
    c.addPath(path); c.setFillColor(rgb(40, 60, 200)); c.fillPath()
    c.restoreGState()

    c.saveGState()
    c.addPath(path); c.clip()
    let grad = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [
        rgb(76, 201, 240), rgb(67, 97, 238), rgb(63, 55, 201)] as CFArray, locations: [0, 0.5, 1])!
    c.drawLinearGradient(grad, start: CGPoint(x: 280, y: 924), end: CGPoint(x: 744, y: 100), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    // top sheen
    let sheen = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [
        rgb(255, 255, 255, 0.22), rgb(255, 255, 255, 0)] as CFArray, locations: [0, 1])!
    c.drawLinearGradient(sheen, start: CGPoint(x: 0, y: 924), end: CGPoint(x: 0, y: 560), options: [])
    c.restoreGState()

    // Inner edge highlight
    c.saveGState()
    c.addPath(path); c.clip()
    c.addPath(path); c.setStrokeColor(rgb(255, 255, 255, 0.18)); c.setLineWidth(4); c.strokePath()
    c.restoreGState()

    // Brackets (with soft drop shadow) + highlight dot
    let frame = CGRect(x: 512 - 235, y: 512 - 235, width: 470, height: 470)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -8), blur: 14, color: rgb(10, 20, 100, 0.35))
    brackets(c, rect: frame, arm: 150, lineWidth: 60, color: rgb(255, 255, 255))
    c.setFillColor(rgb(255, 196, 46))
    c.fillEllipse(in: CGRect(x: 512 - 78, y: 512 - 78, width: 156, height: 156))
    c.restoreGState()
    return c.makeImage()!
}

func menuIcon(_ px: Int) -> CGImage {
    let c = makeContext(px)
    let s = CGFloat(px) / 18
    c.scaleBy(x: s, y: s)
    brackets(c, rect: CGRect(x: 2.4, y: 2.4, width: 13.2, height: 13.2), arm: 4.4, lineWidth: 1.6, color: rgb(0, 0, 0))
    c.setFillColor(rgb(0, 0, 0))
    c.fillEllipse(in: CGRect(x: 9 - 2.3, y: 9 - 2.3, width: 4.6, height: 4.6))
    return c.makeImage()!
}

// Iconset
let sizes: [(Int, String)] = [(16, "16x16"), (32, "16x16@2x"), (32, "32x32"), (64, "32x32@2x"), (128, "128x128"),
    (256, "128x128@2x"), (256, "256x256"), (512, "256x256@2x"), (512, "512x512"), (1024, "512x512@2x")]
for (px, name) in sizes { png(appIcon(px), iconset.appendingPathComponent("icon_\(name).png")) }
png(appIcon(1024), res.appendingPathComponent("AppIcon-1024.png"))
png(menuIcon(18), res.appendingPathComponent("MenuBarIcon.png"))
png(menuIcon(36), res.appendingPathComponent("MenuBarIcon@2x.png"))

let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", iconset.path, "-o", res.appendingPathComponent("AppIcon.icns").path]
try! p.run(); p.waitUntilExit()

// Optional preview sheet
if CommandLine.arguments.count > 1 {
    let W = 1500, H = 1100
    let c = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.setFillColor(rgb(236, 238, 242)); c.fill(CGRect(x: 0, y: 0, width: W, height: H))
    c.draw(appIcon(1024), in: CGRect(x: 20, y: 60, width: 1024, height: 1024))
    var x = 1080
    for px in [128, 32, 16] {
        c.draw(appIcon(px), in: CGRect(x: x, y: 900, width: px, height: px)); x += px + 30
    }
    // same sizes at actual pixels, plus enlarged 16/32 for inspection
    c.interpolationQuality = .none
    c.draw(appIcon(32), in: CGRect(x: 1080, y: 700, width: 128, height: 128))
    c.draw(appIcon(16), in: CGRect(x: 1230, y: 700, width: 128, height: 128))
    // menu bars
    for (i, dark) in [false, true].enumerated() {
        let y = 520 - i * 80
        c.setFillColor(dark ? rgb(40, 40, 44) : rgb(246, 246, 248))
        c.fill(CGRect(x: 1080, y: y, width: 380, height: 56))
        let img = menuIcon(36)
        // tint: draw as mask
        c.saveGState()
        c.clip(to: CGRect(x: 1100, y: y + 10, width: 36, height: 36), mask: img)
        c.setFillColor(dark ? rgb(255, 255, 255) : rgb(0, 0, 0))
        c.fill(CGRect(x: 1100, y: y + 10, width: 36, height: 36))
        c.restoreGState()
        c.saveGState()
        c.clip(to: CGRect(x: 1160, y: y - 4, width: 144, height: 144 * 1), mask: img)
        c.restoreGState()
    }
    png(c.makeImage()!, URL(fileURLWithPath: CommandLine.arguments[1]))
}
print("done")
