import CoreGraphics
import Foundation

/// A small grey copy of the screen, enough to recognize a patch of it again a moment later.
public struct GrayFrame: Sendable {
    public let width, height: Int
    public var pixels: [UInt8]
    public init(width: Int, height: Int, pixels: [UInt8]) { self.width = width; self.height = height; self.pixels = pixels }
}

/// Follows whatever is under a drawing, so it stays attached to a face, a game piece or a scrolling canvas.
/// It knows nothing about what the thing is: it looks for the same pattern near where it was last seen.
public struct Tracker: Sendable {
    /// Centre, in frame pixels.
    public private(set) var center: CGPoint
    private var velocity = CGPoint.zero
    private var pattern: [Float] = []
    private let offsets: [(x: Int, y: Int)]
    private static let reach = 18

    /// Nil when there is nothing distinctive to hold on to, such as a plain background.
    public init?(_ frame: GrayFrame, around box: CGRect) {
        let w = min(max(box.width, 10), 90), h = min(max(box.height, 10), 90)
        let step = max(1, Int((max(w, h) / 22).rounded(.up)))
        offsets = stride(from: -Int(h / 2), through: Int(h / 2), by: step).flatMap { y in
            stride(from: -Int(w / 2), through: Int(w / 2), by: step).map { (x: $0, y: y) }
        }
        center = CGPoint(x: box.midX, y: box.midY)
        guard let p = sample(frame, Int(center.x.rounded()), Int(center.y.rounded())) else { return nil }
        pattern = p
    }

    /// Reads the patch with its brightness and contrast evened out. Nil at the edge or where it is flat.
    private func sample(_ f: GrayFrame, _ cx: Int, _ cy: Int) -> [Float]? {
        var out = [Float](), sum: Float = 0, inside = 0
        out.reserveCapacity(offsets.count)
        for o in offsets {
            let x = cx + o.x, y = cy + o.y
            let here = x >= 0 && y >= 0 && x < f.width && y < f.height
            if here { inside += 1 }
            let v = here ? Float(f.pixels[y * f.width + x]) : 128
            out.append(v); sum += v
        }
        guard inside * 4 >= offsets.count * 3 else { return nil }
        let mean = sum / Float(out.count)
        var power: Float = 0
        for i in out.indices { out[i] -= mean; power += out[i] * out[i] }
        guard power / Float(out.count) > 20 else { return nil }
        let k = 1 / power.squareRoot()
        for i in out.indices { out[i] *= k }
        return out
    }

    private func score(_ f: GrayFrame, _ x: Int, _ y: Int) -> Float {
        guard let p = sample(f, x, y) else { return -1 }
        var s: Float = 0
        for i in p.indices { s += p[i] * pattern[i] }
        return s
    }

    /// Moves to the best match nearby. Returns false, and stays put, when it is not there.
    public mutating func update(_ f: GrayFrame) -> Bool {
        let x0 = Int((center.x + velocity.x).rounded()), y0 = Int((center.y + velocity.y).rounded())
        func look(_ x: Int, _ y: Int) -> (s: Float, x: Int, y: Int) {
            // Standing still wins a tie, so drawings do not drift over repeating patterns.
            let far = Float(abs(x - x0) + abs(y - y0)) * 0.0008
            return (score(f, x, y) - far, x, y)
        }
        // A rough sweep, then a close look at the few best places: on a repeating pattern the rough
        // winner is often the wrong repeat.
        var rough = [look(Int(center.x.rounded()), Int(center.y.rounded()))]
        for dy in stride(from: -Self.reach, through: Self.reach, by: 2) {
            for dx in stride(from: -Self.reach, through: Self.reach, by: 2) { rough.append(look(x0 + dx, y0 + dy)) }
        }
        var best = rough[0]
        for start in rough.sorted(by: { $0.s > $1.s }).prefix(6) {
            for dy in -1...1 { for dx in -1...1 {
                let c = look(start.x + dx, start.y + dy)
                if c.s > best.s { best = c }
            } }
        }
        guard best.s > 0.55 else { velocity = .zero; return false }
        // Between pixels, from how quickly the match falls off on each side.
        func between(_ a: Float, _ b: Float, _ c: Float) -> CGFloat {
            let d = a - 2 * b + c
            return d < -0.0001 ? CGFloat(min(max((a - c) / (2 * d), -0.5), 0.5)) : 0
        }
        let mid = score(f, best.x, best.y)
        let next = CGPoint(x: CGFloat(best.x) + between(score(f, best.x - 1, best.y), mid, score(f, best.x + 1, best.y)),
                           y: CGFloat(best.y) + between(score(f, best.x, best.y - 1), mid, score(f, best.x, best.y + 1)))
        velocity = CGPoint(x: (next.x - center.x) * 0.8, y: (next.y - center.y) * 0.8)
        center = next
        // Things turn and change slowly. Learn a little of the new look, only from a confident match.
        if best.s > 0.8, best.s < 0.985, let p = sample(f, best.x, best.y) {
            for i in pattern.indices { pattern[i] = pattern[i] * 0.9 + p[i] * 0.1 }
            let power = pattern.reduce(0) { $0 + $1 * $1 }.squareRoot()
            if power > 0 { for i in pattern.indices { pattern[i] /= power } }
        }
        return true
    }
}
