import SwiftUI
import TandemCore

/// Words that type themselves out. Lines are broken before anything is shown, so no word jumps to the next line halfway through.
struct Bubble: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let lines: [String]
    /// The room it needs once everything has been typed.
    let size: CGSize
    let scale: CGFloat
    var origin = CGPoint.zero
    var started = Date()
    /// Dark on a light part of the screen, light on a dark one, so it always stands out.
    var dark = false
    /// A question stays until it is answered.
    var stays = false
    /// What it is about. The first drop comes from there.
    var from: CGPoint?

    static let pad = CGSize(width: 18, height: 12)
    static func scale(_ display: CGRect) -> CGFloat { Words.scale(display.width) }
    private static let fonts: [NSFont] = [1, 1.15].map { k in
        let plain = NSFont.systemFont(ofSize: 16 * k)
        return plain.fontDescriptor.withDesign(.serif).flatMap { NSFont(descriptor: $0, size: 16 * k) } ?? plain
    }
    static func font(_ k: CGFloat) -> NSFont { fonts[k > 1 ? 1 : 0] }
    static func lineHeight(_ k: CGFloat) -> CGFloat { 23 * k }

    init(_ text: String, scale k: CGFloat) {
        self.text = text
        scale = k
        let full = Self.width(text, k)
        // A short second line looks like a mistake, so two or three lines share the words evenly.
        let widest = 320 * k
        var limit = widest
        var broken = Self.wrap(text, widest, k)
        if broken.count > 1, broken.count < 5, !text.contains(where: \.isNewline) {
            var w = max(150 * k, full / CGFloat(broken.count))
            while w < widest {
                let next = Self.wrap(text, w, k)
                if next.count <= broken.count { broken = next; limit = w; break }
                w += 8 * k
            }
        }
        lines = broken
        size = CGSize(width: min(limit, broken.map { Self.width($0, k) }.max() ?? 0) + Self.pad.width * 2 * k,
                      height: CGFloat(broken.count) * Self.lineHeight(k) + Self.pad.height * 2 * k)
    }

    var rect: CGRect { CGRect(origin: origin, size: size) }
    /// Quick enough not to be waited for, slow enough to be seen.
    var typing: Double { min(1.6, 0.12 + Double(text.count) / 70) }
    var reading: Double { min(14, max(3.5, 1.6 + Double(text.count) * 0.06)) }

    static func width(_ s: String, _ k: CGFloat) -> CGFloat { ceil((s as NSString).size(withAttributes: [.font: font(k)]).width) }

    private static func wrap(_ text: String, _ width: CGFloat, _ k: CGFloat) -> [String] {
        text.split(whereSeparator: \.isNewline).flatMap { part -> [String] in
            let s = NSAttributedString(string: String(part), attributes: [.font: font(k)]), setter = CTTypesetterCreateWithAttributedString(s)
            var out: [String] = [], at = 0
            while at < s.length {
                let n = max(1, CTTypesetterSuggestLineBreak(setter, at, Double(width)))
                out.append((s.string as NSString).substring(with: NSRange(location: at, length: n)).trimmingCharacters(in: .whitespaces))
                at += n
            }
            return out
        }
    }
}

struct BubbleView: View {
    let bubble: Bubble
    let hovered: Bool
    let animate: Bool
    let close: () -> Void
    /// Fixes the moment shown, for pictures.
    var moment: Double?
    @State private var finished = false
    @State private var start = Start()
    private var fill: Color { Color(nsColor: Look.tone(bubble.dark ? 0x1F1E1D : 0xFAF9F5)) }
    private var text: Color { Color(nsColor: Look.tone(bubble.dark ? 0xFAF9F5 : 0x141413)) }
    @Environment(\.accessibilityReduceMotion) private var still
    /// How long the liquid takes to come to rest once the words are there.
    private static let settle = 0.55

    var body: some View {
        TimelineView(.animation(paused: finished || !animate)) { t in
            let _ = Beat.tick(t.date)
            let rest = bubble.typing + Self.settle
            face(finished || !animate && moment == nil ? rest : min(rest, max(0, moment ?? start.since(bubble.started, t.date))))
        }
        .transition(.asymmetric(insertion: .identity, removal: .scale(scale: 0.7).combined(with: .opacity)))
        .task(id: bubble.id) {
            try? await Task.sleep(for: .seconds(bubble.typing + Self.settle + Start.slack))
            if !Task.isCancelled { finished = true }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(bubble.text)
    }

    private func face(_ now: Double) -> some View {
        // The drop forms first, then the words begin.
        let lead = still ? 0 : 0.16, progress = min(1, max(0, (now - lead) / (bubble.typing - lead * 0.5)))
        let k = bubble.scale, total = bubble.lines.reduce(0) { $0 + $1.count }
        // Letters fade in over the last few places instead of popping up one by one.
        let soft = 5.0, head = progress >= 1 ? Double(total) + soft : progress * (Double(total) + soft)
        var start = 0
        let rows = bubble.lines.map { line -> (text: String, start: Int) in defer { start += line.count }; return (line, start) }
        let visible = rows.filter { Double($0.start) < head || $0.start == 0 }
        let width = visible.map { row -> CGFloat in
            let n = head - Double(row.start)
            if n >= Double(row.text.count) { return Bubble.width(row.text, k) }
            // Between two letters, so the edge glides.
            let whole = Int(n), a = Bubble.width(String(row.text.prefix(whole)), k), b = Bubble.width(String(row.text.prefix(whole + 1)), k)
            return a + (b - a) * CGFloat(n - Double(whole))
        }.max() ?? 0
        // The next line opens up smoothly as the one before it ends.
        let opened = visible.dropFirst().reduce(1.0) { $0 + min(1, max(0, (head - Double($1.start)) / 4)) }
        let shape = RoundedRectangle(cornerRadius: 20 * k, style: .continuous)
        let box = CGSize(width: max(8 * k, width) + Bubble.pad.width * 2 * k, height: (CGFloat(opened) * Bubble.lineHeight(k)) + Bubble.pad.height * 2 * k)
        let resting = still || now >= bubble.typing + Self.settle
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(visible.enumerated()), id: \.offset) { _, row in
                Text(ink(row.text, head - Double(row.start), soft)).font(Font(Bubble.font(k))).foregroundStyle(text)
                    .lineLimit(1).fixedSize().frame(height: Bubble.lineHeight(k))
            }
        }
        .frame(width: max(8 * k, width), height: CGFloat(opened) * Bubble.lineHeight(k), alignment: .topLeading)
        .padding(.horizontal, Bubble.pad.width * k).padding(.vertical, Bubble.pad.height * k)
        .clipShape(shape)
        .background(alignment: .topLeading) {
            if resting { shape.fill(fill).overlay(sheen(shape)) } else {
                Liquid(parts: liquid(box, now, progress, lines: CGFloat(opened)), color: fill, softness: 5 * k)
                    .frame(width: box.width + Self.margin * 2, height: box.height + Self.margin * 2).offset(x: -Self.margin, y: -Self.margin)
            }
        }
        .compositingGroup().shadow(color: .black.opacity(0.1), radius: 1.5, y: 0.5).shadow(color: .black.opacity(0.17), radius: 16, y: 6)
        .overlay(alignment: .topLeading) {
            if hovered {
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(fill)
                        .frame(width: 20, height: 20).background(text, in: Circle()).overlay(Circle().strokeBorder(fill, lineWidth: 1.5))
                }
                .buttonStyle(.plain).accessibilityLabel("Dismiss").offset(x: -8, y: -8)
            }
        }
        .frame(width: bubble.size.width, height: bubble.size.height, alignment: .topLeading)
    }

    private static let margin: CGFloat = 60

    /// Light catching the top edge, as on the surface of water.
    private func sheen(_ shape: RoundedRectangle) -> some View {
        shape.strokeBorder(LinearGradient(colors: bubble.dark ? [.white.opacity(0.28), .white.opacity(0.07)] : [.white, .black.opacity(0.09)],
                                          startPoint: .top, endPoint: .bottom))
    }

    /// The body, the drop it came from, and a swell that runs ahead of the words.
    private func liquid(_ box: CGSize, _ now: Double, _ progress: Double, lines: CGFloat) -> [Liquid.Part] {
        let k = bubble.scale, m = Self.margin
        // Swells quickly, goes a little too far, and comes to rest.
        func spring(_ t: Double) -> CGFloat { t <= 0 ? 0 : CGFloat(1 - exp(-9 * t) * cos(15 * t)) }
        let grown = spring(now), ended = max(0, now - bubble.typing)
        let wobble = CGFloat((ended > 0 ? exp(-7 * ended) : 1) * sin(now * 15)) * 2.2 * k
        let w = max(4, box.width * min(1.05, 0.25 + 0.75 * grown) + wobble), h = max(4, box.height * grown - wobble)
        let body = CGRect(x: m - wobble / 2, y: m + (box.height - h) / 2, width: w, height: h)
        // From the side that faces what it is about.
        let full = bubble.rect, about = bubble.from ?? CGPoint(x: full.minX - 40, y: full.maxY + 20)
        let way = CGVector(dx: about.x - full.minX - box.width / 2, dy: about.y - full.minY - box.height / 2), far = max(1, hypot(way.dx, way.dy))
        let reach = 1 / max(abs(way.dx / far) / (box.width / 2), abs(way.dy / far) / (box.height / 2), 0.001)
        let gone = CGFloat(Wet.ramp(now, 0.2, 0.4)), out = reach + 22 * k * (1 - gone) - 12 * k * gone
        let start = CGPoint(x: m + box.width / 2 + way.dx / far * min(out, reach + 34 * k), y: m + box.height / 2 + way.dy / far * min(out, reach + 34 * k))
        // A neck joins it to what it is about, thinning away from the far end.
        let thin = CGFloat(1 - Wet.ramp(now, 0.04, 0.35)), thick = 0.4 * 16 * k
        let tip = CGPoint(x: start.x + way.dx / far * 12 * k, y: start.y + way.dy / far * 12 * k)
        let root = CGPoint(x: m + box.width / 2 + way.dx / far * max(0, reach - 8 * k), y: m + box.height / 2 + way.dy / far * max(0, reach - 8 * k))
        var parts: [Liquid.Part] = [.box(body, 20 * k)]
        if thin > 0 { parts.append(.neck(root, tip, thick * (0.7 + 1.1 * thin), thick * 1.5 * thin * thin)) }
        // The front of the bubble leads the words and is drawn back in when they end.
        // On later lines the words are no longer at the edge.
        let swell = CGFloat(progress < 1 ? min(1, now / 0.2) : exp(-9 * ended)) * max(0, 2 - lines)
        parts.append(.drop(CGPoint(x: body.maxX - 9 * k + 5 * k * swell, y: body.maxY - h * 0.5 + CGFloat(sin(now * 9)) * 4 * k), min(h * 0.42, 17 * k) * swell))
        return parts
    }

    private func ink(_ line: String, _ head: Double, _ soft: Double) -> AttributedString {
        let whole = Int(max(0, head - soft)), letters = Array(line)
        guard whole < letters.count else { return AttributedString(line) }
        var out = AttributedString(String(letters.prefix(whole)))
        for i in whole..<min(letters.count, Int(max(0, head)) + 1) {
            var c = AttributedString(String(letters[i]))
            c.foregroundColor = text.opacity(min(1, max(0, (head - Double(i)) / soft)))
            out += c
        }
        return out
    }
}
