import SwiftUI
import TandemCore

/// A step of a diagram: a drop that wells up into a pill and stays slightly uneven.
struct InkStep: View {
    let rect: CGRect
    let text: String
    let scale: CGFloat
    let color: RGB
    var round = false
    var words: RGB?
    /// Seconds since it began to appear, and a number that makes each one uneven in its own way.
    let t: Double
    let seed: Double

    /// It drifts for a while, slows down and stops.
    static let life = 6.5
    private var phase: Double { let slow = max(0, t - 4.5); return min(t, 4.5) + slow - slow * slow / 4 }

    var body: some View {
        let k = Wet.spring(t), wide = max(1, rect.width - rect.height * (round ? 0.5 : 0.42)), plain = Words.serif(16 * scale, .semibold)
        // Small enough for its longest word, which is never broken.
        let longest = text.split(separator: " ").map { Words.room(String($0), plain, within: 2000).width }.max() ?? 0
        ZStack {
            if k > 0.01 { outline(k).fill(Color(color)) }
            Text(text).font(Font(longest > wide ? Words.serif(16 * scale * wide / longest * 0.98, .semibold) : plain)).foregroundStyle(Color(words ?? (color.contrast(Palette.ivory) > 2.6 ? Palette.ivory : Palette.ink)))
                .multilineTextAlignment(.center).minimumScaleFactor(0.7)
                .frame(width: wide, height: rect.height).position(x: rect.midX, y: rect.midY)
                .opacity(Wet.ramp(t, 0.2, 0.5))
        }
    }

    /// The edge drifts on its own, further while it is still arriving.
    private func outline(_ k: Double) -> Path {
        let w = rect.width / 2 * k, h = rect.height / 2 * k, r = round ? 0 : min(w, h), drift = rect.height * (0.03 + 0.03 * exp(-1.5 * max(0, t)))
        var edge: [CGPoint] = []
        if round {
            edge = (0..<40).map { let a = Double($0) / 40 * 2 * .pi; return CGPoint(x: cos(a) * w, y: sin(a) * h) }
        } else {
            // Clockwise from the top left: along the top, round the end, back along the bottom, round the other end.
            let flat = max(0, w - r), along = max(3, Int(flat * 2 / max(6, h * 0.45)))
            for i in 0..<along { edge.append(CGPoint(x: -flat + flat * 2 * Double(i) / Double(along), y: -h)) }
            for i in 0..<9 { let a = -Double.pi / 2 + Double(i) / 9 * .pi; edge.append(CGPoint(x: flat + cos(a) * r, y: sin(a) * h)) }
            for i in 0..<along { edge.append(CGPoint(x: flat - flat * 2 * Double(i) / Double(along), y: h)) }
            for i in 0..<9 { let a = Double.pi / 2 + Double(i) / 9 * .pi; edge.append(CGPoint(x: -flat + cos(a) * r, y: sin(a) * h)) }
        }
        let time = phase, u = 1 / rect.height
        return Smooth(points: edge.map { p in
            // Slow waves across the shape, different above and below.
            let push = sin(p.x * u * 1.5 + p.y * u * 1.9 + time * 1.1 + seed) + 0.5 * sin(p.x * u * 3.1 - p.y * u * 2.6 - time * 0.8 + seed * 2)
            let side = sin(p.y * u * 3.1 + time * 0.9 + seed * 3)
            return CGPoint(x: rect.midX + p.x + side * drift * 0.7, y: rect.midY + p.y + push * drift)
        }, closed: true).path(in: .zero)
    }
}

/// Bars that rise out of one pool. They are one shape, so they join where they meet.
struct BarPool: View {
    /// The top of each bar, then a point on the zero line.
    let points: [CGPoint]
    let width: CGFloat
    let color: RGB
    let t: Double

    /// Between one bar starting and the next.
    static let gap = 0.07
    /// How deep the base is.
    static func foot(_ width: CGFloat) -> CGFloat { width * 0.31 }
    static func life(_ n: Int) -> Double { gap * Double(n) + 2 }

    static func rise(_ t: Double) -> Double { t <= 0 ? 0 : 1 - exp(-6 * t) * (cos(11 * t) + 0.545 * sin(11 * t)) }

    var body: some View {
        let tops = points.dropLast(), zero = points.last?.y ?? 0, foot = Self.foot(width), pad = width * 0.7 + 20
        let from = (tops.map(\.x).min() ?? 0) - width / 2, to = (tops.map(\.x).max() ?? 0) + width / 2
        let high = min(zero, tops.map(\.y).min() ?? zero), low = max(zero + foot, tops.map(\.y).max() ?? zero), over = (low - high) * 0.4
        let area = CGRect(x: from - pad, y: high - over - pad, width: to - from + pad * 2, height: low - high + over * 2 + pad * 2)
        // Everything stops dead at the end: a chart that moves cannot be read.
        let ended = t >= Self.life(points.count)
        Liquid(parts: [base(from, to, zero, foot, area)] + tops.enumerated().map { i, p in
            let after = t - Self.gap * Double(i), k = ended ? 1 : Self.rise(after)
            let sway = ended ? 0 : width * 0.05 * exp(-3 * max(0, after)) * sin(after * 11 + Double(i) * 2)
            // From inside the base, so there is never a seam.
            let down = p.y > zero, root = zero + foot / 2, edge = down ? zero + foot : zero, end = edge + (p.y - edge) * k
            return .box(CGRect(x: p.x - width / 2 + sway - area.minX, y: min(root, end) - area.minY, width: width, height: abs(end - root)), width * 0.27)
        }, color: Color(color), softness: width * 0.1)
        .frame(width: area.width, height: area.height).offset(x: area.minX, y: area.minY)
    }

    private func base(_ from: CGFloat, _ to: CGFloat, _ zero: CGFloat, _ foot: CGFloat, _ area: CGRect) -> Liquid.Part {
        let over = width * 0.16, h = foot * Wet.out(t / 0.12)
        return .box(CGRect(x: from - over - area.minX, y: zero + foot - h - area.minY, width: to - from + over * 2, height: h), foot / 2)
    }
}
