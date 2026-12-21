// Draws the app icon from Sources/TandemCore/Emblem.swift. Run by build-app.sh, which joins the two files.
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
func color(_ hex: Int) -> CGColor { CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1) }

for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128), ("128x128@2x", 256),
                   ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    let c = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let k = CGFloat(px) / 1024, plate = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil)
    c.scaleBy(x: k, y: k)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -10 * k), blur: 24 * k, color: CGColor(gray: 0, alpha: 0.28))
    c.addPath(plate); c.setFillColor(color(0xFAF9F5)); c.fillPath()
    c.restoreGState()
    c.addPath(plate); c.clip()
    c.drawLinearGradient(CGGradient(colorsSpace: nil, colors: [color(0xFDFCFA), color(0xF1EFE7)] as CFArray, locations: nil)!,
                         start: CGPoint(x: 0, y: 924), end: CGPoint(x: 0, y: 100), options: [])
    // Small sizes get a bigger mark, so it stays clear in lists.
    let side: CGFloat = px <= 32 ? 560 : 470
    c.translateBy(x: 512 - side / 2, y: 512 + side / 2); c.scaleBy(x: side / 100, y: -side / 100)
    c.addPath(Emblem.front); c.setFillColor(color(0x141413)); c.fillPath()
    c.addPath(Emblem.back()); c.setFillColor(color(0xD97757)); c.fillPath()
    try NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent("icon_\(name).png"))
}
