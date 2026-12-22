import SwiftUI
import TandemCore

/// The bar swells, and a question pours down out of it. The two are one liquid.
struct Drip: View {
    let size: CGSize
    let t: Double

    static let bar: CGFloat = 48, corner: CGFloat = 24
    static let life = 0.9
    /// Three quarters open. The words and buttons appear from here, and are where they will stay.
    static let ready = 0.155
    static func open(_ t: Double) -> Double { t <= 0 ? 0 : 1 - exp(-7 * t) * (cos(10 * t) + 0.7 * sin(10 * t)) }
    private static let margin: CGFloat = 24

    var body: some View {
        let k = Self.open(t), m = Self.margin, narrow = 14 * (1 - min(1, k)), down = Self.bar + (size.height - Self.bar) * k
        // It starts inside the bar and ends as the whole of it, so there is no seam at rest.
        let top = Self.bar * 0.3 * (1 - min(1, k))
        Canvas { g, _ in
            // Less runny as it settles, so it ends as exactly the shape it rests in.
            Wet.join(g, Look.surface, blur: 8 * (1 - Wet.ramp(t, 0.3, 0.75)) + 0.3) { l in
                l.fill(Path(roundedRect: CGRect(x: m, y: m, width: size.width, height: min(size.height, Self.bar)), cornerRadius: Self.corner), with: .color(.white))
                let pool = CGRect(x: m + narrow, y: m + top, width: size.width - narrow * 2, height: down - top)
                l.fill(Wet.ripple(pool, corner: Self.corner, drift: 7 * sin(.pi * Wet.ramp(t, 0, 0.25)), t * 9), with: .color(.white))
            }
        }
        .frame(width: size.width + m * 2, height: size.height + m * 2).offset(x: -m, y: -m)
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}
