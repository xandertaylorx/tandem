import SwiftUI
import TandemCore

/// Once, the first time Tandem opens: a second cursor is pulled out of the first, and the two lock together.
struct Hello: View {
    let t: Double
    static let life = 2.0, size = CGSize(width: 460, height: 300)

    var body: some View {
        let side: CGFloat = 104, k = side / 100, mid = CGPoint(x: Self.size.width / 2, y: Self.size.height / 2)
        let lock = Wet.pen((t - 1.15) / 0.38), leave = Wet.pen((t - 1.74) / 0.26), come = Wet.spring(t * 1.4) * (1 - leave)
        // The ink cursor starts to the left, and comes to the middle as they lock.
        let home = CGPoint(x: mid.x - side * (0.5 + 0.62 * (1 - lock)), y: mid.y - side / 2)
        let pull = Wet.out((t - 0.22) / 0.62), snap = 0.74
        let root = CGPoint(x: home.x + 50 * k, y: home.y + 50 * k), far = side * 1.32
        let drop = CGPoint(x: root.x + far * pull, y: root.y + 6 * k * pull)
        ZStack {
            Canvas { g, _ in
                let w = 400 * come, h = 210 * come
                g.addFilter(.shadow(color: .black.opacity(0.22), radius: 16, y: 6))
                g.fill(Wet.ripple(CGRect(x: mid.x - w / 2, y: mid.y - h / 2, width: w, height: h), corner: h / 2, drift: 3 * (1 - Wet.ramp(t, 0.2, 1.2)) + 9 * leave, t * 6), with: .color(Color(Palette.ivory)))
            }
            Canvas { g, _ in
                guard come > 0.02 else { return }
                g.translateBy(x: mid.x, y: mid.y); g.scaleBy(x: come, y: come); g.translateBy(x: -mid.x, y: -mid.y)
                let form = min(1.06, Wet.spring((t - snap - 0.04) * 1.3))
                Wet.join(g, Color(Palette.clay), blur: t < snap + 0.5 ? 5 : 0.4) { l in
                    if t > 0.22, t < snap {
                        // The neck thins from both ends to the middle, then snaps.
                        let thin = Wet.ramp(t, 0.36, snap), half = CGPoint(x: (root.x + drop.x) / 2, y: (root.y + drop.y) / 2), pinch = 13 * (1 - thin) + 2.6
                        l.fill(Wet.taper(root, half, 17 * k * (1 - thin) + 2, pinch), with: .color(.white))
                        l.fill(Wet.taper(half, drop, pinch, 14 * k), with: .color(.white))
                    }
                    if t > 0.22, form < 0.96, lock == 0 {
                        let r = (10 + 17 * pull) * k * (1 - 0.8 * max(0, form))
                        l.fill(Path(ellipseIn: CGRect(x: drop.x - r, y: drop.y - r, width: r * 2, height: r * 2)), with: .color(.white))
                    }
                    if form > 0.02 { l.fill(second(home, drop, k, form, lock), with: .color(.white)) }
                }
                let burst = t - snap
                if burst > 0, burst < 0.45 {
                    let c = CGPoint(x: (root.x + drop.x) / 2, y: (root.y + drop.y) / 2)
                    for i in 0..<6 {
                        let a = Double(i) / 6 * 2 * .pi + 0.4, d = 5 + 30 * Wet.out(burst / 0.4), r = (1.7 + 1.5 * Wet.chance(i, 12.9898)) * (1 - Wet.ramp(burst, 0.1, 0.45))
                        g.fill(Path(ellipseIn: CGRect(x: c.x + cos(a) * d - r, y: c.y + sin(a) * d - r, width: r * 2, height: r * 2)), with: .color(Color(Palette.clay)))
                    }
                }
                // Stretches as the drop is pulled from it.
                let tug = 0.16 * exp(-pow((t - 0.3) / 0.1, 2))
                g.translateBy(x: home.x, y: home.y); g.scaleBy(x: k * (1 + tug), y: k * (1 - tug * 0.35))
                g.fill(Path(Emblem.front), with: .color(Color(Palette.ink)))
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
    }

    /// A whole cursor that folds into the open one behind the first: its tip draws back into its notch.
    private func second(_ home: CGPoint, _ drop: CGPoint, _ k: CGFloat, _ form: Double, _ lock: Double) -> Path {
        let small = 0.74 * form, whole = Emblem.frontLine.map { CGPoint(x: drop.x + ($0.x - 40) * k * small, y: drop.y + ($0.y - 40) * k * small) }
        let b = Emblem.backLine(), open = [b[1], b[0], b[1], b[2]].map { CGPoint(x: home.x + $0.x * k, y: home.y + $0.y * k) }
        let line = CGMutablePath()
        line.addLines(between: zip(whole, open).map { CGPoint(x: $0.x + ($1.x - $0.x) * lock, y: $0.y + ($1.y - $0.y) * lock) })
        line.closeSubpath()
        let width = Emblem.width * k * (small + (1 - small) * lock)
        return Path(line.union(line.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 10)))
    }
}
