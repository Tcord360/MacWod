// Draws the MacWod app icon and writes an .iconset folder. Usage: swift make_icon.swift <out.iconset>
import AppKit

let out = CommandLine.arguments[1]
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)

func render(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px)
    let inset = s * 0.1
    let body = NSRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let bg = NSBezierPath(roundedRect: body, xRadius: s * 0.18, yRadius: s * 0.18)
    NSGradient(colors: [NSColor(white: 0.32, alpha: 1), NSColor(white: 0.12, alpha: 1)])!.draw(in: bg, angle: -60)

    // Four "clear glass" tiles
    let pad = body.width * 0.13
    let gap = body.width * 0.08
    let tile = (body.width - pad * 2 - gap) / 2
    for r in 0..<2 {
        for c in 0..<2 {
            let rect = NSRect(x: body.minX + pad + CGFloat(c) * (tile + gap),
                              y: body.minY + pad + CGFloat(r) * (tile + gap), width: tile, height: tile)
            let p = NSBezierPath(roundedRect: rect, xRadius: tile * 0.26, yRadius: tile * 0.26)
            NSColor(white: 1, alpha: 0.16).setFill()
            p.fill()
            NSColor(white: 1, alpha: 0.55).setStroke()
            p.lineWidth = max(1, s * 0.008)
            p.stroke()
        }
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try! render(size).write(to: URL(fileURLWithPath: "\(out)/icon_\(size)x\(size).png"))
    try! render(size * 2).write(to: URL(fileURLWithPath: "\(out)/icon_\(size)x\(size)@2x.png"))
}
