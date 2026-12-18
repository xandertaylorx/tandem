// Draws the app icon: two pointers flying together. Usage: swift scripts/icon.swift out.iconset
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func pointer(_ x: CGFloat, _ y: CGFloat, _ s: CGFloat, _ color: NSColor) {
    let p = NSBezierPath()
    for (i, q) in [(0, 0), (0, -17), (4, -13), (6.8, -19.4), (9.8, -18), (7, -12), (12.4, -12)].enumerated() {
        let point = NSPoint(x: x + CGFloat(q.0) * s, y: y + CGFloat(q.1) * s)
        if i == 0 { p.move(to: point) } else { p.line(to: point) }
    }
    p.close()
    p.lineJoinStyle = .round
    p.lineWidth = 34
    NSColor(white: 0.08, alpha: 1).set(); p.stroke()
    color.set(); p.fill()
}

for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128), ("128x128@2x", 256),
                   ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current!.cgContext.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
    NSColor(white: 0.08, alpha: 1).set()
    NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186).fill()
    pointer(470, 800, 24, .white)
    pointer(270, 640, 24, NSColor(red: 1, green: 0.76, blue: 0.2, alpha: 1))
    try rep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent("icon_\(name).png"))
}
