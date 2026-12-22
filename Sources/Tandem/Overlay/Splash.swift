import SwiftUI
import TandemCore

/// Something that happens once on the screen and is gone: drops, mostly. It never takes a click.
struct Splash: Identifiable {
    enum Kind {
        /// What was said has been taken. The centre of the drop that heard it, and its size.
        case heard(CGPoint, CGFloat)
    }
    let id = UUID()
    let born = Date()
    let kind: Kind

    var life: Double {
        switch kind {
        case .heard: return 0.95
        }
    }
    /// The room it needs.
    var area: CGRect {
        switch kind {
        case .heard(let c, let r): return CGRect(x: c.x - r * 4.6, y: c.y - r * 3.6, width: r * 9.2, height: r * 7.2)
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
                }
            }
        }
        .frame(width: splash.area.width, height: splash.area.height).allowsHitTesting(false).accessibilityHidden(true)
    }

    private func heard(_ c: CGPoint, _ R: CGFloat, _ t: Double) -> some View {
        Liquid(parts: (0..<14).map { i in
            let a = Double(i) * 2.39996, d = R * (0.42 + (2 + 0.47 * Double(i % 4)) * Wet.out(t / 0.45))
            return .drop(CGPoint(x: c.x + cos(a) * d, y: c.y + sin(a) * d * 0.7), R * (0.158 - 0.021 * Double(i % 5)) * (1 - Wet.ramp(t, 0.15, 0.95)))
        }, color: Color(Palette.ivory), softness: R * 0.05)
        .shadow(color: .black.opacity(0.3), radius: 1.5, y: 0.5).shadow(color: .black.opacity(0.2), radius: 5, y: 2)
    }
}
