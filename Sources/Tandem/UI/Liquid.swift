import SwiftUI
import TandemCore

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

/// Tandem's mark, alive: the second pointer drops back and catches up while it works, and leans away with your voice.
struct TandemMark: View {
    let phase: Agent.Phase
    var listening = false
    var level: Float = 0
    @Environment(\.accessibilityReduceMotion) private var still
    private var busy: Bool { phase == .thinking || phase == .acting || phase == .watching }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 40, paused: !busy || still)) { t in
            let beat = busy && !still ? (1 - cos(t.date.timeIntervalSinceReferenceDate * 5.2)) * 6 : 0
            Canvas { g, size in
                let k = size.width / 100 * 0.74, away = CGFloat(beat) + (listening ? CGFloat(min(level * 1.4, 1)) * 13 : 0)
                g.translateBy(x: size.width * 0.11, y: size.height * 0.11)
                g.scaleBy(x: k, y: k)
                g.fill(Path(Emblem.front), with: .color(Look.text))
                g.fill(Path(Emblem.back(away)), with: .color(Look.accent))
            }
        }
        .frame(width: 26, height: 26).opacity(phase == .paused || phase == .suspended ? 0.45 : 1).accessibilityHidden(true)
    }

    /// One colour, so macOS can tint it to suit the menu bar.
    static let menuBar: NSImage = {
        let side: CGFloat = 18, mark: CGFloat = 15
        let image = NSImage(size: NSSize(width: side, height: side), flipped: true) { _ in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            c.translateBy(x: (side - mark) / 2, y: (side - mark) / 2)
            c.scaleBy(x: mark / 100, y: mark / 100)
            c.addPath(Emblem.front)
            c.addPath(Emblem.back())
            c.fillPath()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Tandem"
        return image
    }()
}
