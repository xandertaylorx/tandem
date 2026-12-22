import SwiftUI
import TandemCore

/// One drop that listens. Quiet, it breathes. While you talk, lobes push out of its edge and turn slowly.
struct VoiceBlob: View {
    let level: Float
    var listening = true
    var busy = false
    var faded = false
    var radius: CGFloat = 30
    /// When what was said was taken. The drop bursts and a calm one wells up in its place.
    var taken: Date?
    @State private var meter = Meter()
    @State private var born = Date()
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.moment) private var moment

    /// Rises with the voice and falls slowly, so it never flickers.
    final class Meter {
        private var talk = 0.0, last = 0.0
        func step(_ level: Float, _ now: Double) -> Double {
            let dt = min(0.05, max(0, now - last)), want = min(1, Double(level) * 1.6)
            last = now
            talk += (want - talk) * (1 - exp(-dt * (want > talk ? 28 : 7)))
            return talk
        }
    }

    var body: some View {
        TimelineView(.animation(paused: still || moment != nil)) { line in
            let t = moment ?? (still ? 9 : line.date.timeIntervalSince(born)), since = taken.map { line.date.timeIntervalSince($0) } ?? 99
            let talk = still ? 0 : moment != nil ? min(1, Double(level) * 1.6) : meter.step(listening ? level : 0, t)
            let away = 26 * talk + (busy && !still ? (1 - cos(t * 5.2)) * 6 : 0)
            // Shrinks away as it bursts, then comes back calm.
            let k = still ? 1 : since < 0.45 ? 1 - Wet.out(since / 0.45) : since < 9 ? Wet.spring((since - 0.55) * 1.1) : Wet.spring(t * 1.1)
            let R = radius * k, side = radius * 3.8
            ZStack {
                Liquid(parts: Self.parts(still ? 0 : t, talk, R, side / 2), color: Color(Palette.ivory), softness: max(1, radius * 0.13))
                    .shadow(color: .black.opacity(0.10), radius: 1.5, y: 0.5).shadow(color: .black.opacity(0.2), radius: 9, y: 3)
                Canvas { g, size in
                    let k = R * 0.9 / 100
                    guard k > 0.01 else { return }
                    g.translateBy(x: size.width / 2 - 50 * k, y: size.height / 2 - 50 * k)
                    g.scaleBy(x: k, y: k)
                    g.fill(Path(Emblem.front), with: .color(Color(Palette.ink)))
                    g.fill(Path(Emblem.back(away)), with: .color(Color(Palette.clay)))
                }
                .opacity(faded ? 0.45 : 1)
            }
            .frame(width: side, height: side)
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    static func parts(_ t: Double, _ talk: Double, _ R: CGFloat, _ c: CGFloat) -> [Liquid.Part] {
        let wob = 0.04 + 0.06 * talk
        return [.drop(CGPoint(x: c, y: c), R * (1 + 0.08 * talk))] + (0..<7).map { i in
            let n = Double(i), a = n / 7 * 2 * .pi + t * 1.3
            // Two slow waves that never line up, so no lobe repeats itself.
            let uneven = wob * (sin(t * 2.3 + n * 1.9) + 0.6 * sin(t * 3.7 - n * 2.7))
            let d = R * (0.82 + 0.42 * talk * (0.5 + 0.5 * sin(t * 13 + n * 2.1)) + uneven)
            return .drop(CGPoint(x: c + cos(a) * d, y: c + sin(a) * d), R * 0.27)
        }
    }
}
