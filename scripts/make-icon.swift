#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

// Renders a macOS HIG-proportioned squircle TrackTap app icon (glass trackpad with
// 4 corner hot-zones and left/right brightness & volume edge strips) and compiles it
// into Resources/AppIcon.icns via `iconutil`.

func drawIcon(size: CGFloat) -> NSImage {
    let image = NSImage(size: NSSize(width: size, height: size))
    image.lockFocus()
    guard let ctx = NSGraphicsContext.current?.cgContext else {
        image.unlockFocus()
        return image
    }

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    let scale = size / 1024.0
    ctx.scaleBy(x: scale, y: scale)

    // Apple HIG macOS icon grid: ~824x824 squircle centered in 1024x1024 canvas.
    let inset: CGFloat = 100.0
    let box = CGRect(x: inset, y: inset, width: 1024.0 - inset * 2, height: 1024.0 - inset * 2)
    let squircle = CGPath(roundedRect: box, cornerWidth: 186.0, cornerHeight: 186.0, transform: nil)

    // Soft drop shadow beneath squircle.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 34, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.36))
    ctx.addPath(squircle)
    ctx.setFillColor(CGColor(red: 0.08, green: 0.10, blue: 0.15, alpha: 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // Clip to squircle for background gradients and trackpad artwork.
    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.clip()

    let colorSpace = CGColorSpaceCreateDeviceRGB()

    // Deep anodized charcoal-slate vertical gradient.
    let bgColors = [
        CGColor(red: 0.17, green: 0.20, blue: 0.27, alpha: 1.0),
        CGColor(red: 0.10, green: 0.12, blue: 0.17, alpha: 1.0),
        CGColor(red: 0.06, green: 0.07, blue: 0.11, alpha: 1.0),
    ] as CFArray
    if let bgGradient = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.55, 1.0]) {
        ctx.drawLinearGradient(bgGradient, start: CGPoint(x: 512, y: box.maxY), end: CGPoint(x: 512, y: box.minY), options: [])
    }

    // Subtle ambient top glow.
    let glowColors = [
        CGColor(red: 0.30, green: 0.65, blue: 1.0, alpha: 0.24),
        CGColor(red: 0.30, green: 0.65, blue: 1.0, alpha: 0.0),
    ] as CFArray
    if let glow = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 1.0]) {
        ctx.drawRadialGradient(
            glow,
            startCenter: CGPoint(x: 512, y: 800),
            startRadius: 0,
            endCenter: CGPoint(x: 512, y: 800),
            endRadius: 560,
            options: []
        )
    }

    // Inner glass rim.
    ctx.addPath(squircle)
    ctx.setLineWidth(4.0)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.16))
    ctx.strokePath()

    // Trackpad glass surface rectangle.
    let padRect = CGRect(x: 204, y: 292, width: 616, height: 440)
    let padPath = CGPath(roundedRect: padRect, cornerWidth: 56, cornerHeight: 56, transform: nil)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.45))
    ctx.addPath(padPath)
    ctx.setFillColor(CGColor(red: 0.13, green: 0.16, blue: 0.22, alpha: 0.96))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.addPath(padPath)
    ctx.setLineWidth(14.0)
    ctx.setStrokeColor(CGColor(red: 0.88, green: 0.93, blue: 1.0, alpha: 0.34))
    ctx.strokePath()

    // Left edge brightness strip (warm amber/gold).
    let leftStrip = CGRect(x: padRect.minX + 32, y: padRect.minY + 132, width: 22, height: 176)
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 18, color: CGColor(red: 1.0, green: 0.74, blue: 0.24, alpha: 0.65))
    ctx.addPath(CGPath(roundedRect: leftStrip, cornerWidth: 11, cornerHeight: 11, transform: nil))
    ctx.setFillColor(CGColor(red: 1.0, green: 0.78, blue: 0.32, alpha: 0.95))
    ctx.fillPath()
    ctx.restoreGState()

    // Right edge volume strip (crisp sky cyan).
    let rightStrip = CGRect(x: padRect.maxX - 54, y: padRect.minY + 132, width: 22, height: 176)
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 18, color: CGColor(red: 0.24, green: 0.76, blue: 1.0, alpha: 0.70))
    ctx.addPath(CGPath(roundedRect: rightStrip, cornerWidth: 11, cornerHeight: 11, transform: nil))
    ctx.setFillColor(CGColor(red: 0.30, green: 0.82, blue: 1.0, alpha: 0.96))
    ctx.fillPath()
    ctx.restoreGState()

    // Four corner hot-zone dots (double-tap targets).
    let cornerDots: [(CGPoint, CGColor)] = [
        (CGPoint(x: padRect.minX + 68, y: padRect.maxY - 68), CGColor(red: 0.45, green: 0.74, blue: 1.0, alpha: 1.0)),
        (CGPoint(x: padRect.maxX - 68, y: padRect.maxY - 68), CGColor(red: 0.98, green: 0.42, blue: 0.56, alpha: 1.0)),
        (CGPoint(x: padRect.minX + 68, y: padRect.minY + 68), CGColor(red: 1.0, green: 0.56, blue: 0.30, alpha: 1.0)),
        (CGPoint(x: padRect.maxX - 68, y: padRect.minY + 68), CGColor(red: 0.32, green: 0.86, blue: 0.56, alpha: 1.0)),
    ]

    for (center, color) in cornerDots {
        // Outer double-tap ring
        ctx.saveGState()
        let ringRect = CGRect(x: center.x - 36, y: center.y - 36, width: 72, height: 72)
        ctx.addEllipse(in: ringRect)
        ctx.setLineWidth(6.0)
        ctx.setStrokeColor(color.copy(alpha: 0.42) ?? color)
        ctx.strokePath()

        // Inner glowing dot
        ctx.setShadow(offset: .zero, blur: 16, color: color.copy(alpha: 0.65) ?? color)
        let dotRect = CGRect(x: center.x - 19, y: center.y - 19, width: 38, height: 38)
        ctx.addEllipse(in: dotRect)
        ctx.setFillColor(color)
        ctx.fillPath()
        ctx.restoreGState()
    }

    // Center subtle concentric tap ripple.
    let center = CGPoint(x: padRect.midX, y: padRect.midY)
    for (radius, alpha) in [(94.0 as CGFloat, 0.14 as CGFloat), (54.0, 0.24)] {
        ctx.addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        ctx.setLineWidth(8.0)
        ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: alpha))
        ctx.strokePath()
    }
    ctx.addEllipse(in: CGRect(x: center.x - 18, y: center.y - 18, width: 36, height: 36))
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.88))
    ctx.fillPath()

    ctx.restoreGState()
    image.unlockFocus()
    return image
}

func savePNG(_ image: NSImage, pixels: Int, to url: URL) throws {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixels,
        pixelsHigh: pixels,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        throw NSError(domain: "IconGen", code: 1)
    }
    rep.size = NSSize(width: pixels, height: pixels)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    image.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
    NSGraphicsContext.restoreGraphicsState()

    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "IconGen", code: 2)
    }
    try data.write(to: url)
}

let args = CommandLine.arguments
let outputICNS = args.count > 1 ? args[1] : "Resources/AppIcon.icns"
let previewPNG = args.count > 2 ? args[2] : nil

let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("TrackTapIcon-\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tempDir) }

let master = drawIcon(size: 1024)
if let previewPNG {
    try savePNG(master, pixels: 1024, to: URL(fileURLWithPath: previewPNG))
}

let entries: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

for (name, px) in entries {
    try savePNG(master, pixels: px, to: tempDir.appendingPathComponent(name))
}

let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", tempDir.path, "-o", outputICNS]
try process.run()
process.waitUntilExit()
guard process.terminationStatus == 0 else {
    fputs("iconutil failed with status \(process.terminationStatus)\n", stderr)
    exit(process.terminationStatus)
}
print("Generated \(outputICNS)")
