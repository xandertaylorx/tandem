import SwiftUI

/// Shapes that run together where they are close, like drops of water. Blurring them and then keeping only what is
/// dense enough makes the necks between them.
struct Liquid: View {
    enum Part { case drop(CGPoint, CGFloat); case box(CGRect, CGFloat) }
    let parts: [Part]
    let color: Color
    var softness: CGFloat = 7

    var body: some View {
        Canvas { g, size in
            g.addFilter(.alphaThreshold(min: 0.5, color: color))
            g.addFilter(.blur(radius: softness))
            g.drawLayer { layer in
                for p in parts {
                    switch p {
                    case .drop(let c, let r) where r > 0.3:
                        layer.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)), with: .color(.white))
                    case .box(let r, let corner) where r.width > 0 && r.height > 0:
                        layer.fill(Path(roundedRect: r, cornerRadius: min(corner, r.height / 2, r.width / 2), style: .continuous), with: .color(.white))
                    default: break
                    }
                }
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// Tandem's mark: two drops that belong together. They rest side by side, circle each other while it works and swell with your voice.
struct TandemMark: View {
    let phase: Agent.Phase
    var listening = false
    var level: Float = 0
    @Environment(\.accessibilityReduceMotion) private var still
    private var busy: Bool { phase == .thinking || phase == .acting || phase == .watching }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 40, paused: !busy || still)) { t in
            let turn = busy && !still ? t.date.timeIntervalSinceReferenceDate * 3.4 : -0.75
            let voice = listening ? CGFloat(min(level * 1.4, 1)) : 0
            // Now and then the small one leaves far enough to part, then is drawn back in.
            let reach = 7.6 + (busy && !still ? 1.6 * CGFloat(sin(turn * 0.7)) : 0) + voice * 1.5
            let middle = CGPoint(x: 13 - cos(turn) * 2.6, y: 13 - sin(turn) * 2.6)
            Liquid(parts: [.drop(middle, 5.6 + voice * 2), .drop(CGPoint(x: 13 + cos(turn) * reach, y: 13 + sin(turn) * reach), 3.7 + voice)],
                   color: Look.accent, softness: 1.3)
        }
        .frame(width: 26, height: 26).opacity(phase == .paused || phase == .suspended ? 0.45 : 1)
        .animation(.easeOut(duration: 0.1), value: level)
    }
}
