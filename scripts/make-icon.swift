#!/usr/bin/env swift
import AppKit
import Foundation

// Compiles Resources/AppIcon-1024.png into a multi-resolution macOS .icns bundle using `iconutil`.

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
    let ctx = NSGraphicsContext(bitmapImageRep: rep)
    ctx?.imageInterpolation = .high
    NSGraphicsContext.current = ctx
    image.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
    NSGraphicsContext.restoreGraphicsState()

    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "IconGen", code: 2)
    }
    try data.write(to: url)
}

let args = CommandLine.arguments
let outputICNS = args.count > 1 ? args[1] : "Resources/AppIcon.icns"
let inputPNG = args.count > 2 ? args[2] : "Resources/AppIcon-1024.png"

guard let master = NSImage(contentsOfFile: inputPNG) else {
    fputs("Could not load master icon at \(inputPNG)\n", stderr)
    exit(1)
}

let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("TrackTapIcon-\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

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

var exitCode: Int32 = 0
do {
    for (name, px) in entries {
        try savePNG(master, pixels: px, to: tempDir.appendingPathComponent(name))
    }

    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
    process.arguments = ["-c", "icns", tempDir.path, "-o", outputICNS]
    try process.run()
    process.waitUntilExit()
    exitCode = process.terminationStatus
} catch {
    try? FileManager.default.removeItem(at: tempDir)
    fputs("Failed to generate icon: \(error)\n", stderr)
    exit(1)
}
try? FileManager.default.removeItem(at: tempDir)
guard exitCode == 0 else {
    fputs("iconutil failed with status \(exitCode)\n", stderr)
    exit(exitCode)
}
print("Generated \(outputICNS)")
