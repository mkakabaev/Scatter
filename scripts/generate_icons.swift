#!/usr/bin/env swift
import AppKit
import Foundation

// AppIcon — proportions traced from the color grid reference:
// tile ≈ 0.327 of icon edge; gap ≈ 0.037; outer pad ≈ 0.155. All four tiles axis-aligned.

struct Tile {
    var center: CGPoint // unit coords, origin bottom-left of icon square
    var size: CGFloat   // unit fraction of icon edge
    var color: NSColor
}

func macSquirclePath(in rect: CGRect) -> NSBezierPath {
    NSBezierPath(roundedRect: rect, xRadius: rect.width * 0.2237, yRadius: rect.height * 0.2237)
}

func roundedRectPath(centeredAt center: CGPoint, size: CGFloat, corner: CGFloat) -> NSBezierPath {
    let rect = CGRect(x: center.x - size / 2, y: center.y - size / 2, width: size, height: size)
    return NSBezierPath(roundedRect: rect, xRadius: corner, yRadius: corner)
}

func referenceTiles() -> [Tile] {
    // Aligned 2×2 from measured grid centers (bottom-origin).
    let tile: CGFloat = 0.327
    let shift: CGFloat = 0.02
    let tl = CGPoint(x: 0.321 - shift, y: 0.678 + shift)
    let tr = CGPoint(x: 0.685 + shift, y: 0.678 + shift)
    let bl = CGPoint(x: 0.321 - shift, y: 0.313 - shift)
    let br = CGPoint(x: 0.685 + shift, y: 0.313 - shift)

    return [
        Tile(center: tl, size: tile, color: NSColor(calibratedRed: 0.88, green: 0.54, blue: 0.44, alpha: 1)),
        Tile(center: tr, size: tile, color: NSColor(calibratedRed: 0.42, green: 0.55, blue: 0.69, alpha: 1)),
        Tile(center: bl, size: tile, color: NSColor(calibratedRed: 0.47, green: 0.62, blue: 0.63, alpha: 1)),
        Tile(center: br, size: tile, color: NSColor(calibratedRed: 0.90, green: 0.74, blue: 0.56, alpha: 1)),
    ]
}

func drawAppIcon(size: CGFloat) -> NSImage {
    let tiles = referenceTiles()
    return NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
        NSGraphicsContext.current?.imageInterpolation = .high
        NSGraphicsContext.current?.shouldAntialias = true

        let bg = NSColor(calibratedWhite: 0.11, alpha: 1)
        bg.setFill()
        macSquirclePath(in: rect.insetBy(dx: max(size * 0.008, 0.5), dy: max(size * 0.008, 0.5))).fill()

        let corner = max(tiles[0].size * size * 0.26, size <= 32 ? 1.5 : 2)
        for tile in tiles {
            let center = CGPoint(x: tile.center.x * size, y: tile.center.y * size)
            let edge = tile.size * size

            // Soft lift matching the reference comps (skip at tiny sizes).
            if size >= 64 {
                NSColor.black.withAlphaComponent(0.28).setFill()
                roundedRectPath(
                    centeredAt: CGPoint(x: center.x, y: center.y - size * 0.008),
                    size: edge,
                    corner: corner
                ).fill()
            }

            tile.color.setFill()
            roundedRectPath(centeredAt: center, size: edge, corner: corner).fill()
        }
        return true
    }
}

func pngData(from image: NSImage) -> Data {
    let size = image.size
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(size.width.rounded()),
        pixelsHigh: Int(size.height.rounded()),
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        fatalError("bitmap")
    }
    rep.size = size
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    image.draw(in: NSRect(origin: .zero, size: size))
    NSGraphicsContext.restoreGraphicsState()
    guard let data = rep.representation(using: .png, properties: [:]) else {
        fatalError("png")
    }
    return data
}

func writePNG(_ image: NSImage, to path: String) {
    try! pngData(from: image).write(to: URL(fileURLWithPath: path))
    fputs("Wrote \(path) (\(Int(image.size.width.rounded()))²)\n", stderr)
}

let root = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : FileManager.default.currentDirectoryPath
let iconset = (root as NSString).appendingPathComponent("Scatter/Resources/Assets.xcassets/AppIcon.appiconset")
try? FileManager.default.createDirectory(atPath: iconset, withIntermediateDirectories: true)

let appSizes: [(String, CGFloat)] = [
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

for (name, px) in appSizes {
    writePNG(drawAppIcon(size: px), to: (iconset as NSString).appendingPathComponent(name))
}

// Regular imageset for in-app UI (About). AppIcon.appiconset is not loadable via Image("…").
let aboutImage = (root as NSString).appendingPathComponent("Scatter/Resources/Assets.xcassets/AppIconImage.imageset")
try? FileManager.default.createDirectory(atPath: aboutImage, withIntermediateDirectories: true)
writePNG(drawAppIcon(size: 128), to: (aboutImage as NSString).appendingPathComponent("icon_128.png"))
writePNG(drawAppIcon(size: 256), to: (aboutImage as NSString).appendingPathComponent("icon_128@2x.png"))

let docs = (root as NSString).appendingPathComponent("docs")
try? FileManager.default.createDirectory(atPath: docs, withIntermediateDirectories: true)
writePNG(drawAppIcon(size: 1024), to: (docs as NSString).appendingPathComponent("appicon-master.png"))
