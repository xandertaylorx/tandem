import SwiftUI
import TandemCore

/// Something that happens once on the screen and is gone: drops, mostly. It never takes a click.
struct Splash: Identifiable {
    enum Kind {
        /// What was said has been taken. The centre of the drop that heard it, and its size.
        case heard(CGPoint, CGFloat)
        /// A window that has closed turns to liquid and pops. Something small makes fewer, smaller drops.
        case closed(CGRect, small: Bool)
        /// A question has been answered. The panel is already its old size, so nothing is in the way of what comes next.
        case answered(CGRect)
        /// Something was sent, from here.
        case sent(CGPoint)
    }
    let id = UUID()
    let born = Date()
    let kind: Kind

    var life: Double {
        switch kind {
        case .heard: return 0.95
        case .closed: return 1.1
        case .answered: return 0.25
        case .sent: return 0.34
        }
    }
    /// The room it needs.
    var area: CGRect {
        switch kind {
        case .heard(let c, let r): return CGRect(x: c.x - r * 4.6, y: c.y - r * 3.6, width: r * 9.2, height: r * 7.2)
        case .answered(let r): return r.insetBy(dx: -20, dy: -20)
        case .sent(let p): return CGRect(x: p.x - 60, y: p.y - 560, width: 430, height: 620)
        case .closed(let r, let small):
            let far: CGFloat = small ? 170 : 300
            return r.insetBy(dx: -30, dy: -30).union(CGRect(x: r.midX - far, y: r.midY - far, width: far * 2, height: far * 2))
        }
    }
}

struct SplashView: View {
    let splash: Splash
    let animate: Bool

    var body: some View {
        Clock(born: splash.born, life: splash.life, animate: animate) { t in
            if t < splash.life {
                switch splash.kind {
                case .heard(let c, let r): heard(CGPoint(x: c.x - splash.area.minX, y: c.y - splash.area.minY), r, t)
                case .closed(let r, let small): closed(r.offsetBy(dx: -splash.area.minX, dy: -splash.area.minY), small, t)
                case .answered(let r): answered(r.offsetBy(dx: -splash.area.minX, dy: -splash.area.minY), t)
                case .sent(let p): sent(CGPoint(x: p.x - splash.area.minX, y: p.y - splash.area.minY), t)
                }
            }
        }
        .frame(width: splash.area.width, height: splash.area.height).allowsHitTesting(false).accessibilityHidden(true)
    }

    /// A card the size of the window draws in to a drop, hangs for a moment, and bursts.
    @ViewBuilder private func closed(_ r: CGRect, _ small: Bool, _ t: Double) -> some View {
        let c = CGPoint(x: r.midX, y: r.midY), size: CGFloat = small ? 30 : 46, k = small ? 0.55 : 1.0
        Group {
            if t < 0.35 {
                let shut = Wet.pen(t / 0.27), w = r.width + (size - r.width) * shut, h = r.height + (size - r.height) * shut
                Wet.ripple(CGRect(x: c.x - w / 2, y: c.y - h / 2, width: w, height: h), corner: 12 + (size / 2 - 12) * shut, drift: 8 * k * shut * (1 - 0.5 * Wet.ramp(t, 0.24, 0.35)), t * 9)
                    .fill(Color(Palette.ivory))
            } else {
                let u = t - 0.35, n = small ? 9 : 16
                Liquid(parts: (0..<n).map { i in
                    let h1 = Wet.chance(i * 13 + 7, 12.9898), h2 = Wet.chance(i * 13 + 7, 78.233)
                    let a = (Double(i) + h1 * 0.6) / Double(n) * 2 * .pi + 1, d = (215 * (0.5 + 0.5 * h2) * Wet.out(u / 0.6, 4) + 17) * k
                    return .streak(CGPoint(x: c.x + cos(a) * d, y: c.y + sin(a) * d * 0.8 + 150 * k * u * u), 17 * k * (0.4 + 0.6 * h1) * (1 - Wet.ramp(u, 0.18, 0.7)),
                                   angle: a, by: 1 + 0.6 * (1 - Wet.out(u / 0.5, 4)))
                }, color: Color(Palette.ivory), softness: 4 * k)
            }
        }
        .shadow(color: .black.opacity(0.25), radius: 1.5, y: 0.5).shadow(color: .black.opacity(0.2), radius: 9, y: 4)
    }

    /// What poured out of the bar is drawn back up into it. Only what is below the bar is drawn here.
    private func answered(_ r: CGRect, _ t: Double) -> some View {
        let k = 1 - Wet.pen(t / 0.25), bar = CGRect(x: r.minX, y: r.minY, width: r.width, height: Drip.bar)
        return Canvas { g, size in
            // Only the lower half of the bar can be overlapped.
            var hole = Path(CGRect(x: 0, y: bar.midY, width: size.width, height: size.height - bar.midY))
            hole = hole.subtracting(Path(roundedRect: bar, cornerRadius: Drip.corner))
            g.clip(to: hole)
            Wet.join(g, Look.surface, blur: 1 + 7 * min(1, t / 0.06)) { l in
                l.fill(Path(roundedRect: bar, cornerRadius: Drip.corner), with: .color(.white))
                let narrow = 14 * (1 - k), top = 10 * (1 - k)
                l.fill(Path(roundedRect: CGRect(x: r.minX + narrow, y: r.minY + top, width: r.width - narrow * 2, height: Drip.bar - top + (r.height - Drip.bar) * k), cornerRadius: Drip.corner), with: .color(.white))
            }
        }
    }

    /// A drop flies off up and to the right, faster and faster, drawing its tail behind it.
    private func sent(_ p: CGPoint, _ t: Double) -> some View {
        let u = pow(min(1, t / 0.32), 3), gone = 1 - Wet.ramp(t, 0.27, 0.34), r = 15 * Wet.out(t / 0.08) * gone
        func at(_ k: Double) -> CGPoint { CGPoint(x: p.x + 310 * k, y: p.y - 500 * k) }
        let head = at(u), tail = at(max(u * 0.645, u - 0.32))
        return Liquid(parts: [.streak(head, r, angle: atan2(-500, 310), by: 1 + 0.22 * u), .neck(head, tail, r * 0.72 * min(1, u * 12), 0.8 * gone)],
                      color: Color(Palette.clay), softness: 2.5)
    }

    private func heard(_ c: CGPoint, _ R: CGFloat, _ t: Double) -> some View {
        Liquid(parts: (0..<14).map { i in
            let a = Double(i) * 2.39996, d = R * (0.42 + (2 + 0.47 * Double(i % 4)) * Wet.out(t / 0.45))
            return .drop(CGPoint(x: c.x + cos(a) * d, y: c.y + sin(a) * d * 0.7), R * (0.158 - 0.021 * Double(i % 5)) * (1 - Wet.ramp(t, 0.15, 0.95)))
        }, color: Color(Palette.ivory), softness: R * 0.05)
        .shadow(color: .black.opacity(0.3), radius: 1.5, y: 0.5).shadow(color: .black.opacity(0.2), radius: 5, y: 2)
    }
}
