import SwiftUI
import TandemCore

/// How wet things move. The same few curves are used for everything Tandem draws.
enum Wet {
    /// Arrives, goes a little too far once, and settles.
    static func spring(_ t: Double) -> Double { t <= 0 ? 0 : 1 - exp(-7 * t) * cos(10 * t) }
    /// Arrives and stays. For things you read next to, where a wobble is in the way.
    static func calm(_ t: Double) -> Double { t <= 0 ? 0 : 1 - exp(-9 * t) * cos(5.5 * t) }
    /// Slow, quick, slow: a pen moved by a steady hand.
    static func pen(_ x: Double) -> Double { let k = min(1, max(0, x)); return k * k * k * (k * (k * 6 - 15) + 10) }
    static func ramp(_ t: Double, _ a: Double, _ b: Double) -> Double { min(1, max(0, (t - a) / (b - a))) }
    static func out(_ x: Double, _ power: Double = 3) -> Double { 1 - pow(1 - min(1, max(0, x)), power) }
    /// Numbers from 0 to 1 that are always the same for the same drop.
    static func chance(_ i: Int, _ k: Double) -> Double { let v = sin(Double(i) * k) * 43758.5; return v - v.rounded(.down) }

    /// A line that is thicker at one end, with round ends.
    static func taper(_ a: CGPoint, _ b: CGPoint, _ ra: CGFloat, _ rb: CGFloat) -> Path {
        let d = max(0.001, hypot(b.x - a.x, b.y - a.y)), n = CGVector(dx: -(b.y - a.y) / d, dy: (b.x - a.x) / d)
        var p = Path { p in
            p.move(to: CGPoint(x: a.x + n.dx * ra, y: a.y + n.dy * ra)); p.addLine(to: CGPoint(x: b.x + n.dx * rb, y: b.y + n.dy * rb))
            p.addLine(to: CGPoint(x: b.x - n.dx * rb, y: b.y - n.dy * rb)); p.addLine(to: CGPoint(x: a.x - n.dx * ra, y: a.y - n.dy * ra))
            p.closeSubpath()
        }
        for (c, r) in [(a, ra), (b, rb)] { p = p.union(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))) }
        return p
    }

    /// A rounded box whose edge ripples by up to `drift`.
    static func ripple(_ r: CGRect, corner: CGFloat, drift: CGFloat, _ time: Double) -> Path {
        let c = min(corner, r.width / 2, r.height / 2), box = Path(roundedRect: r, cornerRadius: c)
        guard drift > 0.05, r.width > 1, r.height > 1 else { return box }
        let n = 96
        return Smooth(points: (0..<n).map { i in
            let p = box.trimmedPath(from: 0, to: max(0.0005, Double(i) / Double(n))).currentPoint ?? CGPoint(x: r.midX, y: r.minY)
            let y = p.y - r.midY, x = p.x - r.midX
            return CGPoint(x: p.x + drift * 0.65 * (sin(y * 0.034 + time * 1.9) + 0.55 * sin(y * 0.081 - time * 2.6)),
                           y: p.y + drift * 0.65 * (sin(x * 0.036 - time * 1.7) + 0.55 * sin(x * 0.076 + time * 2.3)))
        }, closed: true).path(in: .zero)
    }

    /// Runs shapes together where they are close: blurred, cut where they are dense enough, then softened by a hair so the
    /// edge is not jagged. `draw` fills in white.
    static func join(_ g: GraphicsContext, _ color: Color, blur: CGFloat, _ draw: (inout GraphicsContext) -> Void) {
        g.drawLayer { l in
            l.addFilter(.blur(radius: 0.35))
            l.addFilter(.alphaThreshold(min: 0.5, color: color))
            l.addFilter(.blur(radius: blur))
            l.drawLayer { draw(&$0) }
        }
    }
}

/// Development only: when frames were asked for.
enum Beat {
    nonisolated(unsafe) static var on = false
    nonisolated(unsafe) static var dates: Set<Date> = []
    static func tick(_ d: Date) { if on { dates.insert(d) } }
}

private struct MomentKey: EnvironmentKey { static let defaultValue: Double? = nil }
extension EnvironmentValues {
    /// Fixes the moment shown, in seconds since things began, for pictures.
    var moment: Double? { get { self[MomentKey.self] } set { self[MomentKey.self] = newValue } }
}

/// When something is first seen. Working out where it goes can take a few frames, and those must not be missing from its beginning.
final class Start {
    static let slack = 0.35
    private var born: Date?, seen = Date()
    func since(_ b: Date, _ now: Date) -> Double {
        if born != b { born = b; let late = now.timeIntervalSince(b); seen = late > 0 && late < Self.slack ? now : b }
        return now.timeIntervalSince(seen)
    }
}

/// Tells what is inside how long ago it began, and stops asking for frames once it has come to rest.
struct Clock<Content: View>: View {
    static var slack: Double { Start.slack }
    let born: Date
    /// When everything has settled. Nothing moves after this.
    let life: Double
    let animate: Bool
    @ViewBuilder let content: (Double) -> Content
    @State private var done = false
    @State private var start = Start()
    @Environment(\.moment) private var moment

    var body: some View {
        // As many frames as the display shows. Asking for a set number leaves uneven gaps between them.
        TimelineView(.animation(paused: done || !animate || moment != nil)) { line in
            let _ = Beat.tick(line.date)
            content(min(life, max(0, moment ?? (done || !animate ? life : start.since(born, line.date)))))
        }
        .task(id: born) {
            done = false
            try? await Task.sleep(for: .seconds(max(0, life + Self.slack - Date().timeIntervalSince(born))))
            if !Task.isCancelled { done = true }
        }
    }
}

/// A line that is poured, with a bead of ink at the moving tip that sinks into it when it stops.
struct Poured: View {
    let path: Path
    let color: Color
    var width: CGFloat = 4
    /// How long the pen has been going, and how long it takes.
    let t: Double
    var time = 0.8
    /// Where the line begins. Moves up as it is wiped away from its start.
    var from = 0.0
    var halo = false
    /// Stays at the end, instead of an arrowhead.
    var keepsBead = false
    var bead = true

    static func rest(_ time: Double) -> Double { time + 0.25 }

    var body: some View {
        let room = width * 1.5 + 8, box = path.boundingRect.insetBy(dx: -room, dy: -room)
        let p = Wet.pen(t / time), drawn = path.trimmedPath(from: min(from, p), to: p)
        Canvas { g, _ in
            guard t > 0, p > from, !box.isNull else { return }
            g.translateBy(x: -box.minX, y: -box.minY)
            let sunk = Wet.ramp(t, time, time + 0.25), r = width * (keepsBead ? 1.45 : 0.4 + 1.0 * (1 - sunk))
            let bead = keepsBead || bead && sunk < 1 ? drawn.currentPoint.map { Path(ellipseIn: CGRect(x: $0.x - r, y: $0.y - r, width: r * 2, height: r * 2)) } : nil
            if halo {
                g.drawLayer { l in
                    l.addFilter(.shadow(color: .black.opacity(0.25), radius: 2, y: 0.5))
                    l.drawLayer {
                        $0.stroke(drawn, with: .color(.white), style: StrokeStyle(lineWidth: width + 2.5, lineCap: .round, lineJoin: .round))
                        if let bead { $0.stroke(bead, with: .color(.white), lineWidth: 2.5) }
                    }
                }
            }
            Wet.join(g, color, blur: max(0.6, width * 0.2)) {
                $0.stroke(drawn, with: .color(.white), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
                if let bead { $0.fill(bead, with: .color(.white)) }
            }
        }
        .frame(width: max(1, box.width), height: max(1, box.height)).offset(x: box.minX, y: box.minY)
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}
