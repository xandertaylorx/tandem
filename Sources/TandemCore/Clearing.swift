import CoreGraphics

/// Where the screen is empty and where it is not, worked out from the picture alone, so it holds in any app.
public struct Clutter: Sendable {
    private static let cell = 3
    private let columns: Int, rows: Int
    private let display: CGRect
    /// Running totals of busy cells, so any rectangle can be measured in four look-ups.
    private var sum: [Int32]
    /// The same for brightness.
    private var glow: [Int32]

    /// `quiet` marks areas whose picture no longer counts, such as those under a sheet drawn on top.
    public init(_ f: GrayFrame, display: CGRect, quiet: [CGRect] = []) {
        self.display = display
        columns = f.width / Self.cell
        rows = f.height / Self.cell
        sum = [Int32](repeating: 0, count: (columns + 1) * (rows + 1))
        glow = sum
        let w = display.width / CGFloat(max(1, columns)), h = display.height / CGFloat(max(1, rows))
        for y in 0..<rows {
            var line: Int32 = 0, bright: Int32 = 0
            for x in 0..<columns {
                var low = UInt8.max, high = UInt8.min, total: Int32 = 0
                for j in 0..<Self.cell {
                    let start = (y * Self.cell + j) * f.width + x * Self.cell
                    for p in f.pixels[start..<start + Self.cell] { low = min(low, p); high = max(high, p); total += Int32(p) }
                }
                let c = CGPoint(x: display.minX + (CGFloat(x) + 0.5) * w, y: display.minY + (CGFloat(y) + 0.5) * h)
                let sheet = !quiet.isEmpty && quiet.contains { $0.contains(c) }
                if high - low > 14, !sheet { line += 1 }
                bright += sheet ? 252 : total / Int32(Self.cell * Self.cell)
                glow[(y + 1) * (columns + 1) + x + 1] = glow[y * (columns + 1) + x + 1] + bright
                sum[(y + 1) * (columns + 1) + x + 1] = sum[y * (columns + 1) + x + 1] + line
            }
        }
    }

    /// How much of `r` has something in it, from 0 to 1.
    public func share(_ r: CGRect) -> CGFloat { average(sum, r) ?? 0 }

    /// How light the screen is there, from 0 for black to 1 for white.
    public func light(_ r: CGRect) -> CGFloat { (average(glow, r) ?? 255) / 255 }

    private func average(_ sum: [Int32], _ r: CGRect) -> CGFloat? {
        guard columns > 0, rows > 0 else { return nil }
        let kx = CGFloat(columns) / display.width, ky = CGFloat(rows) / display.height
        func x(_ v: CGFloat, _ rule: FloatingPointRoundingRule) -> Int { min(columns, max(0, Int(((v - display.minX) * kx).rounded(rule)))) }
        func y(_ v: CGFloat, _ rule: FloatingPointRoundingRule) -> Int { min(rows, max(0, Int(((v - display.minY) * ky).rounded(rule)))) }
        let a = x(r.minX, .down), b = x(r.maxX, .up), c = y(r.minY, .down), d = y(r.maxY, .up)
        guard b > a, d > c else { return nil }
        let n = columns + 1
        return CGFloat(sum[d * n + b] - sum[c * n + b] - sum[d * n + a] + sum[c * n + a]) / CGFloat((b - a) * (d - c))
    }
}

extension Layout {
    /// A spot for a reply: close to what it is about, over nothing worth seeing.
    /// `solid` is never covered if there is any alternative. `controls` are avoided even when they look empty, as text fields do.
    public static func settle(_ size: CGSize, near subject: CGRect, in area: CGRect, solid: [CGRect], controls: [CGRect] = [],
                              clutter: Clutter? = nil, current: CGRect? = nil, gap: CGFloat = 16, tidy: CGFloat = 1.6) -> CGRect {
        let room = area.insetBy(dx: 12, dy: 12)
        let lastX = max(room.minX, room.maxX - size.width), lastY = max(room.minY, room.maxY - size.height)
        func cost(_ p: CGPoint) -> CGFloat {
            let r = CGRect(origin: p, size: size), wide = r.insetBy(dx: -gap + 0.5, dy: -gap + 0.5)
            func covered(_ boxes: [CGRect], _ r: CGRect) -> CGFloat {
                boxes.reduce(0) { let i = $1.intersection(r); return $0 + (i.isNull ? 0 : max(1, i.width * i.height)) } / (size.width * size.height)
            }
            let hit = covered(solid, wide)
            // From edge to edge, so a long bubble is not punished for its length.
            let dx = max(0, subject.minX - r.maxX, r.minX - subject.maxX), dy = max(0, subject.minY - r.maxY, r.minY - subject.maxY)
            // Lined up with the subject looks deliberate. This only decides between spots that are otherwise alike.
            let askew = min(abs(r.minX - subject.minX), abs(r.midX - subject.midX), abs(r.midY - subject.midY)) / 6000
            return (hit > 0 ? 100 + hit * 100 : 0) + (clutter?.share(r.insetBy(dx: -4, dy: -4)) ?? 0) * tidy
                + min(1, covered(controls, r)) + hypot(dx, dy) / 900 + askew + (r.midY < subject.minY ? 0.01 : 0)
        }
        func clamp(_ p: CGPoint) -> CGPoint { CGPoint(x: max(room.minX, min(p.x, lastX)), y: max(room.minY, min(p.y, lastY))) }
        // The natural places first, then a sweep of the whole area.
        let left = subject.minX - gap - size.width, right = subject.maxX + gap, above = subject.minY - gap - size.height, below = subject.maxY + gap
        let xs = [subject.midX - size.width / 2, subject.minX, subject.maxX - size.width], ys = [subject.midY - size.height / 2, subject.minY]
        var spots = xs.flatMap { [CGPoint(x: $0, y: below), CGPoint(x: $0, y: above)] } + ys.flatMap { [CGPoint(x: right, y: $0), CGPoint(x: left, y: $0)] }
        for y in stride(from: room.minY, through: lastY, by: 20) { for x in stride(from: room.minX, through: lastX, by: 24) { spots.append(CGPoint(x: x, y: y)) } }
        var best = clamp(spots[0]), least = cost(best)
        for p in spots.dropFirst().map(clamp) { let c = cost(p); if c < least { best = p; least = c } }
        // Staying put is easier to follow than moving somewhere slightly better.
        if let current { let p = clamp(current.origin); if cost(p) < least + 0.2 { best = p } }
        return CGRect(origin: best, size: size)
    }

    /// A square for a sketch: the biggest that fits on empty screen nearby. If nowhere is empty and light enough to
    /// draw on, it goes where it hides least and `paper` says to put a sheet behind it.
    public static func canvas(near subject: CGRect, in area: CGRect, solid: [CGRect], clutter: Clutter?) -> (rect: CGRect, paper: Bool) {
        let short = min(area.width, area.height)
        func spot(_ share: CGFloat) -> CGRect {
            let side = min(short - 24, max(200, short * share))
            return settle(CGSize(width: side, height: side), near: subject, in: area, solid: solid, clutter: clutter, gap: 12, tidy: 14)
        }
        func free(_ r: CGRect) -> Bool { !solid.contains { $0.intersects(r) } }
        guard let clutter else { return (spot(0.42), true) }
        var plain: CGRect?
        for share in [0.52, 0.44, 0.36, 0.28] as [CGFloat] {
            let r = spot(share)
            guard free(r), clutter.share(r) < 0.012 else { continue }
            if clutter.light(r) > 0.8 { return (r, false) }
            plain = plain ?? r
        }
        if let plain { return (plain, true) }
        for share in [0.42, 0.32] as [CGFloat] { let r = spot(share); if free(r) { return (r, true) } }
        return (spot(0.28), true)
    }
}
