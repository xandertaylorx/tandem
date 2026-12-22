import SwiftUI
import TandemCore

/// Something that happens once on the screen and is gone: drops, mostly. It never takes a click.
struct Splash: Identifiable {
    enum Kind {
        /// What was said has been taken. The centre of the drop that heard it, and its size.
        case heard(CGPoint, CGFloat)
        /// A window that has closed turns to liquid and pops. Something small makes fewer, smaller drops.
        case closed(CGRect, small: Bool)
    }
    let id = UUID()
    let born = Date()
    let kind: Kind

    var life: Double {
        switch kind {
        case .heard: return 0.95
        case .closed: return 1.1
        }
    }
    /// The room it needs.
    var area: CGRect {
        switch kind {
        case .heard(let c, let r): return CGRect(x: c.x - r * 4.6, y: c.y - r * 3.6, width: r * 9.2, height: r * 7.2)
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

    private func heard(_ c: CGPoint, _ R: CGFloat, _ t: Double) -> some View {
        Liquid(parts: (0..<14).map { i in
            let a = Double(i) * 2.39996, d = R * (0.42 + (2 + 0.47 * Double(i % 4)) * Wet.out(t / 0.45))
            return .drop(CGPoint(x: c.x + cos(a) * d, y: c.y + sin(a) * d * 0.7), R * (0.158 - 0.021 * Double(i % 5)) * (1 - Wet.ramp(t, 0.15, 0.95)))
        }, color: Color(Palette.ivory), softness: R * 0.05)
        .shadow(color: .black.opacity(0.3), radius: 1.5, y: 0.5).shadow(color: .black.opacity(0.2), radius: 5, y: 2)
    }
}
