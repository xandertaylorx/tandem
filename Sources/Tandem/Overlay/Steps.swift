import SwiftUI
import TandemCore

/// A numbered drop beside the control to use next, while Tandem is showing how something is done.
struct StepDrop: Identifiable, Equatable {
    let id = UUID()
    let number: Int
    /// The circle it belongs to. It moves with it.
    let mark: UUID
    /// What was circled, so the same control asked for again is the same step.
    var target: CGRect
    var point: CGPoint
    let born: Date
    /// The drop before it, and when a later one took over.
    var from: CGPoint?
    var passed: Date?

    static let radius: CGFloat = 17
    static let line = 0.4, wait = 0.33
    /// How long one that is done stays, and how long it takes to go.
    static let linger = 1.7, leave = 0.35
    var rect: CGRect { CGRect(x: point.x - Self.radius, y: point.y - Self.radius, width: Self.radius * 2, height: Self.radius * 2) }
}

struct StepDropView: View {
    let drop: StepDrop
    let point: CGPoint
    var from: CGPoint?
    let animate: Bool
    @Environment(\.moment) private var moment

    var body: some View {
        Clock(born: drop.born, life: StepDrop.wait + InkStep.life, rate: 60, animate: animate) { t in face(t, 0, age: t) }
            .opacity(drop.passed == nil ? 1 : 0)
            .overlay(alignment: .topLeading) {
                if let passed = drop.passed {
                    Clock(born: passed, life: StepDrop.linger + StepDrop.leave, animate: animate) { t in face(99, Wet.pen((t - StepDrop.linger) / StepDrop.leave), age: t + passed.timeIntervalSince(drop.born)) }.id(passed)
                }
            }
            .allowsHitTesting(false).accessibilityElement(children: .ignore).accessibilityLabel("Step \(drop.number)")
    }

    private func face(_ t: Double, _ gone: Double, age: Double) -> some View {
        let first = from == nil || !animate, r = StepDrop.radius * (1 - gone)
        return ZStack(alignment: .topLeading) {
            if let from { Poured(path: Self.path(from, point), color: Color(Palette.ivory), width: 4, t: animate ? t : 9, time: StepDrop.line,
                                    // The line goes with the drop it came from.
                                    from: max(gone, Wet.pen((age - StepDrop.linger) / StepDrop.leave)), bead: false) }
            // The line gets there just before it does.
            InkStep(rect: CGRect(x: point.x - r, y: point.y - r, width: r * 2, height: r * 2), text: gone > 0.4 ? "" : "\(drop.number)", scale: 1.2,
                    color: Palette.ivory, round: true, words: Palette.clay, t: first ? t : t - StepDrop.wait, seed: Double(drop.number) * 1.7)
        }
        .compositingGroup().shadow(color: .black.opacity(0.22), radius: 1.5, y: 0.5).shadow(color: .black.opacity(0.24), radius: 8, y: 3)
    }

    /// Bows upwards, from edge to edge.
    static func path(_ a: CGPoint, _ b: CGPoint) -> Path {
        let far = hypot(b.x - a.x, b.y - a.y), mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 - min(70, far * 0.2))
        // Not over the number it leaves.
        return Path { p in p.move(to: a); p.addQuadCurve(to: b, control: mid) }.trimmedPath(from: min(0.45, StepDrop.radius * 0.9 / max(1, far)), to: 1)
    }
}
