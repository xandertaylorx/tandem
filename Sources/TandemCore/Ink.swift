import CoreGraphics
import Foundation

/// A drawing colour that knows whether it can be read against another one.
public struct RGB: Equatable, Sendable {
    public var r, g, b: Double
    public init(_ r: Double, _ g: Double, _ b: Double) { self.r = r; self.g = g; self.b = b }
    public init(hex: UInt32) {
        self.init(Double(hex >> 16 & 255) / 255, Double(hex >> 8 & 255) / 255, Double(hex & 255) / 255)
    }

    public static let paper = RGB(hex: 0xFFFFFF), ink = RGB(hex: 0x141413), plate = RGB(hex: 0x171615)

    private static let named: [String: UInt32] = [
        // Soft, slightly earthy versions, so whatever is picked goes together.
        "red": 0xC4503A, "orange": 0xD97757, "yellow": 0xE5B84B, "gold": 0xD9A441, "amber": 0xD9A441, "green": 0x6F9460,
        "lime": 0xA3B763, "mint": 0x8FC1A9, "teal": 0x4F9A94, "cyan": 0x7DB7CC, "turquoise": 0x63B5AC, "blue": 0x5B8DBF,
        "navy": 0x2F4560, "indigo": 0x5F679E, "purple": 0x8A6FB0, "violet": 0x9A80C2, "magenta": 0xB85C8E, "pink": 0xDE98A0,
        "brown": 0x8C6547, "tan": 0xD3B48C, "white": 0xFFFFFF, "black": 0x141413, "gray": 0x8F8D86, "grey": 0x8F8D86, "silver": 0xC9C7BE,
        "sky": 0xA9CCE3, "skyblue": 0xA9CCE3, "forestgreen": 0x4E7A4E, "forest": 0x4E7A4E, "olive": 0x7F8048, "saddlebrown": 0x7A5134,
        "sienna": 0x9C5C3D, "peru": 0xC28A54, "chocolate": 0x6B4630, "firebrick": 0xA63E30, "crimson": 0xB23A48, "maroon": 0x743036,
        "coral": 0xE58B70, "salmon": 0xE8A08E, "tomato": 0xD2604A, "peach": 0xF2C7A5, "beige": 0xF0E6D2, "cream": 0xFBF3DF, "ivory": 0xFAF9F0,
        "wheat": 0xEBD3A6, "khaki": 0xDCCB8E, "lavender": 0xC6BBDF, "charcoal": 0x3D3C38, "slate": 0x6A7480,
    ]

    public init?(name: String) {
        let key = name.lowercased().filter { $0.isLetter || $0.isNumber }
        if let hex = Self.named[key] { self.init(hex: hex); return }
        // Shades: towards white, or towards black.
        for (prefix, target, share) in [("light", 1.0, 0.5), ("pale", 1, 0.6), ("dark", 0, 0.38), ("deep", 0, 0.3), ("bright", 0, 0), ("hot", 0, 0)] where key.hasPrefix(prefix) {
            if let hex = Self.named[String(key.dropFirst(prefix.count))] {
                let c = RGB(hex: hex)
                func mix(_ v: Double) -> Double { v + (target - v) * share }
                self.init(mix(c.r), mix(c.g), mix(c.b))
                return
            }
        }
        // “seagreen” is not on the list, but it is certainly a green.
        if let base = Self.named.keys.filter({ $0.count > 2 && key.hasSuffix($0) }).max(by: { $0.count < $1.count }) { self.init(hex: Self.named[base]!); return }
        guard key.count == 6, let n = UInt32(key, radix: 16) else { return nil }
        self.init(hex: n)
    }

    private var luminance: Double {
        func f(_ c: Double) -> Double { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * f(r) + 0.7152 * f(g) + 0.0722 * f(b)
    }

    public func contrast(_ other: RGB) -> Double {
        let a = luminance, b = other.luminance
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    /// This colour if words in it can be read on `background`, otherwise black or white.
    public func readable(on background: RGB) -> RGB {
        if contrast(background) >= 4.5 { return self }
        return RGB.ink.contrast(background) >= RGB.paper.contrast(background) ? .ink : .paper
    }
}

/// Finds room for words, so that labels never land on each other, on what they describe, or off the screen.
public enum Layout {
    public static func place(_ size: CGSize, at wanted: CGPoint, in bounds: CGRect, avoiding: [CGRect], gap: CGFloat = 8) -> CGRect {
        let room = bounds.insetBy(dx: 12, dy: 12)
        func clamp(_ p: CGPoint) -> CGRect {
            CGRect(x: max(room.minX, min(p.x, room.maxX - size.width)), y: max(room.minY, min(p.y, room.maxY - size.height)),
                   width: size.width, height: size.height)
        }
        func overlap(_ r: CGRect) -> CGFloat {
            let wide = r.insetBy(dx: -gap, dy: -gap)
            return avoiding.reduce(0) { let i = $1.intersection(wide); return $0 + (i.isNull ? 0 : max(1, i.width * i.height)) }
        }
        let first = clamp(wanted)
        var best = first, least = overlap(first)
        if least == 0 { return first }
        // Rings of growing distance: the first free spot is also about the nearest.
        for ring in 1...60 {
            var nearest: (CGRect, CGFloat)?
            for step in 0..<24 {
                let a = Double(step) / 24 * 2 * .pi, d = CGFloat(ring) * 16
                let r = clamp(CGPoint(x: wanted.x + cos(a) * d, y: wanted.y + sin(a) * d)), hit = overlap(r)
                let far = hypot(r.minX - wanted.x, r.minY - wanted.y)
                if hit == 0, far < nearest?.1 ?? .infinity { nearest = (r, far) }
                if hit < least { best = r; least = hit }
            }
            if let nearest { return nearest.0 }
        }
        return best
    }

    /// Boxes for steps in order. More than four turn back on a second row, so arrows stay short.
    public static func flow(_ n: Int, in area: CGRect, scale k: CGFloat = 1) -> [CGRect] {
        guard n > 0 else { return [] }
        let tall = area.height > area.width * 1.1
        let perLine = n <= 4 ? n : (n + 1) / 2, lines = (n + perLine - 1) / perLine
        let (long, short) = tall ? (area.height, area.width) : (area.width, area.height)
        let along = long / CGFloat(perLine), across = min(short / CGFloat(lines), 230 * k)
        let w = tall ? min(across * 0.8, 240 * k) : min(along * 0.68, 240 * k), h = tall ? min(along * 0.6, 92 * k) : min(across * 0.6, 92 * k)
        return (0..<n).map { i in
            let line = i / perLine, step = line % 2 == 0 ? i % perLine : perLine - 1 - i % perLine
            let a = along * (CGFloat(step) + 0.5), b = short / 2 + (CGFloat(line) - CGFloat(lines - 1) / 2) * across
            return CGRect(x: area.minX + (tall ? b : a) - w / 2, y: area.minY + (tall ? a : b) - h / 2, width: w, height: h)
        }
    }

    /// Boxes round a circle, clockwise from the top.
    public static func cycle(_ n: Int, in area: CGRect, scale k: CGFloat = 1) -> [CGRect] {
        guard n > 0 else { return [] }
        // Shrink the boxes until neighbours leave room for an arrow.
        for size in stride(from: 1.0, through: 0.4, by: -0.1) {
            let boxes = ring(n, in: area, w: min(area.width * 0.27, 230 * k) * size, h: min(area.height * 0.17, 88 * k) * size)
            let tight = zip(boxes, boxes.dropFirst() + boxes.prefix(1)).contains { n > 1 && $0.insetBy(dx: -9, dy: -9).intersects($1.insetBy(dx: -9, dy: -9)) }
            if !tight || size < 0.45 { return boxes }
        }
        return []
    }

    private static func ring(_ n: Int, in area: CGRect, w: CGFloat, h: CGFloat) -> [CGRect] {
        let rx = min((area.width - w) / 2, area.height * 0.85), ry = (area.height - h) / 2
        return (0..<n).map { i in
            let a = Double(i) / Double(n) * 2 * .pi - .pi / 2
            return CGRect(x: area.midX + cos(a) * rx - w / 2, y: area.midY + sin(a) * ry - h / 2, width: w, height: h)
        }
    }

    /// Small boxes along a stroke, so words can keep off the line without avoiding everything it encloses.
    public static func trail(_ points: [CGPoint], width: CGFloat) -> [CGRect] {
        zip(points, points.dropFirst()).flatMap { a, b -> [CGRect] in
            let n = min(60, max(1, Int(hypot(b.x - a.x, b.y - a.y) / 14)))
            return (0...n).map { i in
                let k = CGFloat(i) / CGFloat(n), w = max(4, width)
                return CGRect(x: a.x + (b.x - a.x) * k - w / 2, y: a.y + (b.y - a.y) * k - w / 2, width: w, height: w)
            }
        }
    }

    /// The point where a line from the middle of `r` towards `p` leaves the box.
    public static func edge(of r: CGRect, towards p: CGPoint, gap: CGFloat = 8) -> CGPoint {
        let c = CGPoint(x: r.midX, y: r.midY), dx = p.x - c.x, dy = p.y - c.y
        guard r.width > 1 || r.height > 1, dx != 0 || dy != 0 else { return c }
        let k = min(dx == 0 ? .infinity : (r.width / 2 + gap) / abs(dx), dy == 0 ? .infinity : (r.height / 2 + gap) / abs(dy))
        return CGPoint(x: c.x + dx * min(k, 1), y: c.y + dy * min(k, 1))
    }
}
