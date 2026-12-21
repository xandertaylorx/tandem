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

    static let pad = CGSize(width: 16, height: 11)
    static func scale(_ display: CGRect) -> CGFloat { Words.scale(display.width) > 1.3 ? 1.15 : 1 }
    static func font(_ k: CGFloat) -> NSFont { .systemFont(ofSize: 15 * k) }
    static func lineHeight(_ k: CGFloat) -> CGFloat { 21 * k }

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
    private var fill: Color { Color(bubble.dark ? .plate : .paper) }
    private var text: Color { Color(bubble.dark ? .paper : .ink) }
    @State private var shown = false

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: finished || !animate)) { t in
            face(finished || !animate && moment == nil ? 1 : min(1, max(0, (moment ?? t.date.timeIntervalSince(bubble.started)) / bubble.typing)))
        }
        .scaleEffect(shown || !animate ? 1 : 0.92, anchor: .topLeading)
        .opacity(shown || !animate ? 1 : 0)
        .onAppear { withAnimation(.spring(duration: 0.28, bounce: 0.2)) { shown = true } }
        .task(id: bubble.id) {
            try? await Task.sleep(for: .seconds(bubble.typing + 0.1))
            if !Task.isCancelled { finished = true }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(bubble.text)
    }

    private func face(_ progress: Double) -> some View {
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
        let shape = RoundedRectangle(cornerRadius: 17 * k, style: .continuous)
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(visible.enumerated()), id: \.offset) { _, row in
                Text(ink(row.text, head - Double(row.start), soft)).font(Font(Bubble.font(k))).foregroundStyle(text)
                    .lineLimit(1).fixedSize().frame(height: Bubble.lineHeight(k))
            }
        }
        .frame(width: max(8 * k, width), height: CGFloat(opened) * Bubble.lineHeight(k), alignment: .topLeading)
        .padding(.horizontal, Bubble.pad.width * k).padding(.vertical, Bubble.pad.height * k)
        .background(fill, in: shape).clipShape(shape)
        .overlay(shape.strokeBorder(bubble.dark ? .white.opacity(0.12) : .black.opacity(0.08)))
        .compositingGroup().shadow(color: .black.opacity(0.08), radius: 2, y: 1).shadow(color: .black.opacity(0.16), radius: 16, y: 6)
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
