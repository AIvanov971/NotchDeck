// Renders the NotchDeck app icon into an .iconset folder.
// Usage: swift Scripts/make-icon.swift build/AppIcon.iconset
import AppKit

let output = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset")
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

func render(_ px: Int) -> Data {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    // Background tile (macOS icon grid: 824/1024 content square).
    let inset = s * 100 / 1024
    let tile = NSRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let tilePath = NSBezierPath(roundedRect: tile, xRadius: tile.width * 0.225, yRadius: tile.width * 0.225)
    NSGradient(colors: [NSColor(calibratedRed: 0.36, green: 0.32, blue: 0.95, alpha: 1),
                        NSColor(calibratedRed: 0.10, green: 0.62, blue: 0.95, alpha: 1)])!
        .draw(in: tilePath, angle: -60)

    // Expanded notch island hanging from the top edge.
    let islandW = tile.width * 0.78, islandH = tile.height * 0.46
    let island = NSRect(x: tile.midX - islandW / 2, y: tile.maxY - islandH - tile.height * 0.08,
                        width: islandW, height: islandH)
    NSColor.black.setFill()
    NSBezierPath(roundedRect: island, xRadius: islandH * 0.28, yRadius: islandH * 0.28).fill()

    // Album tile + progress bar + calendar dot inside the island.
    let pad = islandH * 0.18
    let art = NSRect(x: island.minX + pad, y: island.minY + pad, width: islandH - pad * 2, height: islandH - pad * 2)
    NSGradient(colors: [NSColor.systemPink, NSColor.systemOrange])!
        .draw(in: NSBezierPath(roundedRect: art, xRadius: art.width * 0.2, yRadius: art.width * 0.2), angle: 45)

    let barX = art.maxX + pad
    let barW = island.maxX - pad - barX
    NSColor(white: 1, alpha: 0.9).setFill()
    NSBezierPath(roundedRect: NSRect(x: barX, y: art.maxY - art.height * 0.22, width: barW * 0.8, height: art.height * 0.14),
                 xRadius: art.height * 0.07, yRadius: art.height * 0.07).fill()
    NSColor(white: 1, alpha: 0.45).setFill()
    NSBezierPath(roundedRect: NSRect(x: barX, y: art.midY - art.height * 0.05, width: barW * 0.55, height: art.height * 0.1),
                 xRadius: art.height * 0.05, yRadius: art.height * 0.05).fill()
    NSColor(white: 1, alpha: 0.25).setFill()
    NSBezierPath(roundedRect: NSRect(x: barX, y: art.minY + art.height * 0.08, width: barW, height: art.height * 0.08),
                 xRadius: art.height * 0.04, yRadius: art.height * 0.04).fill()
    NSColor(white: 1, alpha: 0.95).setFill()
    NSBezierPath(roundedRect: NSRect(x: barX, y: art.minY + art.height * 0.08, width: barW * 0.4, height: art.height * 0.08),
                 xRadius: art.height * 0.04, yRadius: art.height * 0.04).fill()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let sizes: [(name: String, px: Int)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32),
    ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256),
    ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024),
]
for (name, px) in sizes {
    try render(px).write(to: output.appendingPathComponent("\(name).png"))
}
print("Wrote \(sizes.count) images to \(output.path)")
