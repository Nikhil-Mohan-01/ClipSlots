#!/usr/bin/env swift
// Generates the app icon PNGs in ClipSlots/Assets.xcassets/AppIcon.appiconset.
//
//     swift scripts/make-app-icon.swift
//
// The art matches the menu bar icon (StatusIcon.swift): a clipboard holding a 2×2 grid of
// numbered slots, on a macOS-style rounded square.

import AppKit

let root = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().deletingLastPathComponent()
let iconSet = root.appendingPathComponent("ClipSlots/Assets.xcassets/AppIcon.appiconset")

/// Draws the icon on a 1024 × 1024 canvas (scaled for smaller sizes).
func drawIcon(in canvas: NSRect) {
    let s = canvas.width / 1024
    func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> NSRect {
        NSRect(x: x * s, y: y * s, width: w * s, height: h * s)
    }

    // Background: rounded square with Apple's icon-grid margins (100 px), soft shadow.
    let tile = r(100, 100, 824, 824)
    let tilePath = NSBezierPath(roundedRect: tile, xRadius: 185 * s, yRadius: 185 * s)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
    shadow.shadowBlurRadius = 24 * s
    shadow.shadowOffset = NSSize(width: 0, height: -10 * s)
    shadow.set()
    NSColor.black.setFill()
    tilePath.fill()
    NSGraphicsContext.restoreGraphicsState()

    let top = NSColor(calibratedRed: 0.36, green: 0.55, blue: 1.00, alpha: 1)
    let bottom = NSColor(calibratedRed: 0.29, green: 0.25, blue: 0.86, alpha: 1)
    NSGradient(starting: bottom, ending: top)!.draw(in: tilePath, angle: 90)

    // Clipboard board.
    let board = NSBezierPath(roundedRect: r(262, 190, 500, 600), xRadius: 64 * s, yRadius: 64 * s)
    NSColor.white.setFill()
    board.fill()

    // Clip.
    let clipColor = NSColor(calibratedWhite: 0.93, alpha: 1)
    let clip = NSBezierPath(roundedRect: r(392, 740, 240, 110), xRadius: 40 * s, yRadius: 40 * s)
    NSGraphicsContext.saveGraphicsState()
    let clipShadow = NSShadow()
    clipShadow.shadowColor = NSColor.black.withAlphaComponent(0.25)
    clipShadow.shadowBlurRadius = 10 * s
    clipShadow.shadowOffset = NSSize(width: 0, height: -4 * s)
    clipShadow.set()
    clipColor.setFill()
    clip.fill()
    NSGraphicsContext.restoreGraphicsState()

    // 2×2 numbered slots.
    let digits = ["1", "2", "3", "4"]
    let origins: [(CGFloat, CGFloat)] = [(322, 480), (522, 480), (322, 260), (522, 260)]
    for (digit, origin) in zip(digits, origins) {
        let slot = NSBezierPath(roundedRect: r(origin.0, origin.1, 180, 180), xRadius: 36 * s, yRadius: 36 * s)
        NSGradient(starting: bottom, ending: top)!.draw(in: slot, angle: 90)
        let font = NSFont.systemFont(ofSize: 120 * s, weight: .bold)
        let text = NSAttributedString(string: digit, attributes: [.font: font, .foregroundColor: NSColor.white])
        let size = text.size()
        text.draw(at: NSPoint(x: (origin.0 + 90) * s - size.width / 2, y: (origin.1 + 90) * s - size.height / 2))
    }
}

func png(pixels: Int) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let context = NSGraphicsContext(bitmapImageRep: rep)!
    context.imageInterpolation = .high
    NSGraphicsContext.current = context
    drawIcon(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

// macOS icon sizes (points) × scales.
var images: [[String: String]] = []
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = points * scale
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        try png(pixels: pixels).write(to: iconSet.appendingPathComponent(name))
        images.append(["idiom": "mac", "size": "\(points)x\(points)", "scale": "\(scale)x", "filename": name])
    }
}

let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
let json = try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
try json.write(to: iconSet.appendingPathComponent("Contents.json"))
print("Wrote \(images.count) icons to \(iconSet.path)")
