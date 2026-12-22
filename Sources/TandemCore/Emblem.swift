import CoreGraphics

/// Tandem's mark: a pointer, and a second one right behind it. Symmetrical about its diagonal, in a square 100 across, y down.
/// Everything that shows the mark draws it from here, the app icon included.
public enum Emblem {
    private static let length: CGFloat = 54, half: CGFloat = 34, notch: CGFloat = 40, soft: CGFloat = 14, gap: CGFloat = 8
    /// Fits both parts into the square with the same space on every side.
    private static let scale: CGFloat = 1.07463, tip: CGFloat = 7.5225

    /// `u` runs forward along the diagonal from the tip, `v` across it.
    private static func at(_ u: CGFloat, _ v: CGFloat) -> CGPoint {
        CGPoint(x: tip + (v - u) * 0.70710678 * scale, y: tip - (u + v) * 0.70710678 * scale)
    }
    public static var tipPoint: CGPoint { CGPoint(x: 1, y: 1) }
    public static var width: CGFloat { soft * scale }
    public static var frontLine: [CGPoint] { [at(0, 0), at(-length, half), at(-notch, 0), at(-length, -half)] }
    public static func backLine(_ away: CGFloat = 0) -> [CGPoint] {
        let s = (soft + gap) * hypot(half, length - notch) / half + away
        return [at(-length - s, half), at(-notch - s, 0), at(-length - s, -half)]
    }

    /// Worked out once. Joining the outline takes a while and it is drawn on every frame.
    nonisolated(unsafe) public static let front: CGPath = {
        let p = CGMutablePath()
        p.addLines(between: frontLine)
        p.closeSubpath()
        return p.union(p.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 10))
    }()
    /// `away` moves the second pointer further behind the first.
    public static func back(_ away: CGFloat = 0) -> CGPath {
        let p = CGMutablePath()
        p.addLines(between: backLine(away))
        return p.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 10)
    }
}
