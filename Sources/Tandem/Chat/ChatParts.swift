import AppKit
import SwiftUI
import TandemCore

extension Look {
    /// What the user said sits on this. Solid, because liquid has no see-through edges.
    static let said = Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? tone(0x3A3835) : tone(0xE8E6DC) })
    static let side = Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? tone(0x191817) : tone(0xF1EFE7) })
    static let pill = Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? tone(0x2A2826) : tone(0xF1EFE7) })
    static let raised = Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? tone(0x2A2826) : tone(0xFFFFFF) })
}

// MARK: Liquid

/// What was said wells up out of the message box: a drop on a neck, which swells into the bubble.
struct Pour: View {
    let t: Double
    static let life = 0.9, room: CGFloat = 70

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height, m = Self.room
            if t >= Self.life { RoundedRectangle(cornerRadius: 20, style: .circular).fill(Look.said) } else {
                Liquid(parts: parts(w, h, m), color: Look.said, softness: 8 * (1 - Wet.ramp(t, 0.4, 0.85)) + 0.3)
                    .frame(width: w + m * 2, height: h + m * 2).offset(x: -m, y: -m)
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    private func parts(_ w: CGFloat, _ h: CGFloat, _ m: CGFloat) -> [Liquid.Part] {
        let k = CGFloat(Wet.calm(t * 1.15)), rise = CGFloat(Wet.out(t / 0.24)), gone = CGFloat(Wet.ramp(t, 0.1, 0.32))
        // Grows from its lower right, where the box it came from is.
        let bw = max(24, w * k), bh = max(24, h * k)
        let box = CGRect(x: m + w - bw, y: m + h - bh + (1 - rise) * 44, width: bw, height: bh)
        // The neck lets go of the box below and is drawn up into the bubble, leaving nothing behind.
        let to = CGPoint(x: m + w - 26, y: box.maxY - 14), from = CGPoint(x: to.x, y: m + h + 52 + (to.y - m - h - 52) * gone)
        return [.box(box, 20), .neck(from, to, 8 * (1 - gone * 0.4), 11 * (1 - gone * 0.4))]
    }
}

/// A drop that simmers while a reply is on its way, and bursts when it is all there.
struct Simmer: View {
    var ending: Date?
    var radius: CGFloat = 8
    @State private var born = Date()
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.moment) private var moment

    var body: some View {
        let side = radius * 5
        TimelineView(.animation(paused: still || moment != nil)) { line in
            let t = moment ?? (still ? 1 : line.date.timeIntervalSince(born)), over = ending.map { line.date.timeIntervalSince($0) } ?? 0
            Liquid(parts: over > 0 ? burst(over, side / 2) : simmer(t, side / 2), color: Look.accent, softness: radius * 0.28)
        }
        .frame(width: side, height: side).accessibilityHidden(true)
    }

    private func simmer(_ t: Double, _ c: CGFloat) -> [Liquid.Part] {
        let R = radius * CGFloat(Wet.calm(t * 1.2))
        // Two round drops that circle, touch and part.
        let a = t * 2.4, apart = R * CGFloat(0.84 + 0.2 * cos(t * 1.9)), dx = CGFloat(cos(a)) * apart, dy = CGFloat(sin(a)) * apart
        return [.drop(CGPoint(x: c + dx, y: c + dy), R * 0.72), .drop(CGPoint(x: c - dx, y: c - dy), R * 0.5)]
    }

    private func burst(_ t: Double, _ c: CGFloat) -> [Liquid.Part] {
        let k = CGFloat(Wet.out(t / 0.4))
        return [.drop(CGPoint(x: c, y: c), radius * (1 - k))] + (0..<6).map { i in
            let a = Double(i) / 6 * 2 * .pi + 0.4, d = radius * 2 * k
            return .drop(CGPoint(x: c + CGFloat(cos(a)) * d, y: c + CGFloat(sin(a)) * d), radius * 0.4 * (1 - k))
        }
    }
}

/// An empty chat: two drops fall together and become the mark.
struct Welcome: View {
    let born: Date
    var choose: (Idea) -> Void = { _ in }
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        VStack(spacing: 26) {
            mark
            // Two rows when they do not fit in one.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { ideas(0..<4) }
                VStack(spacing: 8) { HStack(spacing: 8) { ideas(0..<2) }; HStack(spacing: 8) { ideas(2..<4) } }
            }
        }.padding(.horizontal, 20)
    }

    private func ideas(_ r: Range<Int>) -> some View {
        ForEach(r, id: \.self) { i in IdeaDrop(idea: Idea.all[i], born: born, delay: 0.55 + 0.08 * Double(i)) { choose(Idea.all[i]) } }
    }

    private var mark: some View {
        Clock(born: born, life: 1.6, animate: !still) { t in
            let k = Wet.calm(t * 1.1), join = CGFloat(Wet.out(t / 0.5)), c: CGFloat = 70, R: CGFloat = 34
            VStack(spacing: 18) {
                ZStack {
                    Liquid(parts: [.drop(CGPoint(x: c, y: c), R * CGFloat(k)),
                                   .drop(CGPoint(x: c - 46 * (1 - join), y: c - 26 * (1 - join)), R * 0.5 * (1 - join * 0.5)),
                                   .drop(CGPoint(x: c + 46 * (1 - join), y: c + 18 * (1 - join)), R * 0.42 * (1 - join * 0.5))],
                           color: Look.said, softness: 5)
                    Canvas { g, size in
                        let s = R * 0.92 * CGFloat(k) / 100
                        guard s > 0.01 else { return }
                        g.translateBy(x: size.width / 2 - 50 * s, y: size.height / 2 - 50 * s)
                        g.scaleBy(x: s, y: s)
                        g.fill(Path(Emblem.front), with: .color(Look.text))
                        g.fill(Path(Emblem.back(CGFloat(26 * (1 - Wet.ramp(t, 0.3, 0.9))))), with: .color(Look.accent))
                    }
                }
                .frame(width: c * 2, height: c * 2).accessibilityHidden(true)
                Text("What’s on your mind?").font(Look.words(27)).foregroundStyle(Look.text).opacity(Wet.ramp(t, 0.35, 0.8)).padding(.top, -28)
            }
        }
    }
}

// MARK: Words

/// A reply, drawn from its Markdown. `arriving` fades the last few letters in.
struct Reply: View, Equatable {
    let text: String
    var arriving = false
    /// Drawings in it are new, so they draw themselves in.
    var fresh = false

    var body: some View {
        let blocks = Markdown.parse(text), open = arriving && !text.hasSuffix("```") && !text.hasSuffix("```\n")
        VStack(alignment: .leading, spacing: 11) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { i, b in
                let last = arriving && i == blocks.count - 1
                Piece(block: b, last: last, open: last && open, fresh: fresh).equatable()
            }
        }
        .foregroundStyle(Look.text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
        // Replies are written by a model. Only ordinary links may be opened from them.
        .environment(\.openURL, OpenURLAction { ["https", "http", "mailto"].contains($0.scheme?.lowercased() ?? "") ? .systemAction : .discarded })
    }

    static func styled(_ t: String, fading: Bool = false) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace, failurePolicy: .returnPartiallyParsedIfPossible)
        var s = (try? AttributedString(markdown: t, options: options)) ?? AttributedString(t)
        for run in s.runs where run.inlinePresentationIntent?.contains(.code) == true {
            s[run.range].font = .system(size: 14, design: .monospaced)
            s[run.range].backgroundColor = Look.wash
        }
        for run in s.runs where run.link != nil { s[run.range].foregroundColor = Look.link; s[run.range].underlineStyle = .single }
        if fading {
            var end = s.endIndex
            for i in 0..<14 where end > s.startIndex {
                let before = s.index(beforeCharacter: end)
                s[before..<end].foregroundColor = Look.text.opacity(0.1 + 0.9 * Double(i) / 14)
                end = before
            }
        }
        return s
    }
}

/// One block of a reply. While more arrives, only the last one changes and has to be drawn again.
private struct Piece: View, Equatable {
    let block: Markdown.Block
    let last: Bool
    /// Still being written.
    let open: Bool
    let fresh: Bool

    var body: some View {
        switch block {
        case .heading(let level, let t):
            words(t, last).font(Look.words(level == 1 ? 22 : level == 2 ? 19 : 17).weight(.semibold)).padding(.top, 5)
        case .text(let t): words(t, last).font(Look.words(16)).lineSpacing(5)
        case .item(let depth, let mark, let t):
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Text(mark).font(Look.words(16)).monospacedDigit().foregroundStyle(mark == "•" ? Look.accent : Look.quiet).frame(minWidth: 14, alignment: .trailing)
                words(t, last).font(Look.words(16)).lineSpacing(5)
            }.padding(.leading, CGFloat(depth) * 20).padding(.top, -3)
        case .quote(let t):
            words(t, last).font(Look.words(16)).lineSpacing(5).foregroundStyle(Look.quiet).padding(.leading, 14)
                .overlay(alignment: .leading) { Capsule().fill(Look.accent).frame(width: 3) }
        case .code(let language, let t) where Drawn.draws(language): DrawingCard(source: t, ready: !open, fresh: fresh).equatable()
        case .code(let language, let t): CodeBox(language: language, code: t, arriving: open)
        case .table(let rows): TableBox(rows: rows)
        case .rule: Rectangle().fill(Look.line).frame(height: 1).padding(.vertical, 4)
        }
    }

    private func words(_ t: String, _ last: Bool) -> some View {
        Text(Reply.styled(last ? Markdown.tidy(t) : t, fading: last)).fixedSize(horizontal: false, vertical: true)
    }
}

struct CopyButton: View {
    let text: String
    var label = "Copy"
    @State private var copied = false
    var body: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            copied = true
            Task { try? await Task.sleep(for: .seconds(1.4)); copied = false }
        } label: { Label(copied ? "Copied" : label, systemImage: copied ? "checkmark" : "doc.on.doc") }
            .buttonStyle(QuietButton())
    }
}

struct QuietButton: ButtonStyle {
    @State private var over = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 12)).foregroundStyle(over ? Look.text : Look.quiet)
            .padding(.horizontal, 7).frame(height: 24).background(over ? Look.wash : .clear, in: Capsule())
            .opacity(configuration.isPressed ? 0.6 : 1).contentShape(Capsule()).onHover { over = $0 }
    }
}

struct CodeBox: View {
    let language: String
    let code: String
    /// Still being written: only the lines that change are drawn again.
    var arriving = false
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(Syntax.name(language)).font(.system(size: 12)).foregroundStyle(Look.quiet)
                Spacer()
                CopyButton(text: code)
            }.padding(.leading, 14).padding(.trailing, 6).padding(.top, 6)
            ScrollView(.horizontal) {
                Group {
                    if arriving {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(Array(CodeText.blocks(code, language).enumerated()), id: \.offset) { _, b in CodeBlock(runs: b).equatable() }
                        }
                    } else { Text(CodeText.styled(code, language)) }
                }
                .font(.system(size: 13, design: .monospaced)).lineSpacing(4).fixedSize().padding(.horizontal, 14).padding(.top, 4).padding(.bottom, 14)
            }.scrollIndicators(.automatic)
        }
        .background(Look.side, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Look.line))
    }
}

private struct TableBox: View {
    let rows: [[String]]
    var body: some View {
        Grid(alignment: .topLeading, horizontalSpacing: 20, verticalSpacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                GridRow {
                    ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                        Text(Reply.styled(cell)).font(Look.words(15).weight(i == 0 ? .semibold : .regular)).fixedSize(horizontal: false, vertical: true).padding(.vertical, 7)
                    }
                }
                if i < rows.count - 1 { Rectangle().fill(Look.line).frame(height: 1).gridCellUnsizedAxes(.horizontal) }
            }
        }
    }
}

/// Keeps the newest line in sight as words arrive and the window changes size, unless you have scrolled up to read.
struct Follow: NSViewRepresentable {
    /// Goes back to the end when this changes.
    let sent: UUID?
    var jumps = 0
    /// Told when you scroll away from the newest words, and when you are back.
    var away: (Bool) -> Void = { _ in }

    final class Tail: NSView {
        var sent: UUID?
        var jumps = 0
        var away: (Bool) -> Void = { _ in }
        private(set) var pinned = true { didSet { if pinned != oldValue { away(!pinned) } } }
        private var watching: [NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            watching.forEach(NotificationCenter.default.removeObserver)
            watching = []
            guard window != nil, let scroll = enclosingScrollView, let words = scroll.documentView else { return }
            words.postsFrameChangedNotifications = true
            scroll.contentView.postsFrameChangedNotifications = true
            func on(_ name: Notification.Name, _ from: NSView, _ act: @escaping @MainActor (Tail) -> Void) {
                watching.append(NotificationCenter.default.addObserver(forName: name, object: from, queue: nil) { [weak self] _ in
                    MainActor.assumeIsolated { if let self { act(self) } }
                })
            }
            on(NSView.frameDidChangeNotification, words) { $0.follow() }
            on(NSView.frameDidChangeNotification, scroll.contentView) { $0.follow() }
            on(NSScrollView.didLiveScrollNotification, scroll) { $0.pinned = $0.left < 40 }
            follow()
        }

        /// How much there is below what can be seen.
        private var left: CGFloat {
            guard let scroll = enclosingScrollView, let words = scroll.documentView else { return 0 }
            return words.frame.height - scroll.contentView.bounds.maxY
        }

        func follow() {
            guard pinned, abs(left) > 0.5, let scroll = enclosingScrollView, let words = scroll.documentView else { return }
            scroll.contentView.scroll(to: NSPoint(x: 0, y: max(0, words.frame.height - scroll.contentView.bounds.height)))
            scroll.reflectScrolledClipView(scroll.contentView)
        }

        func jump() { pinned = true; follow() }
    }

    func makeNSView(context: Context) -> Tail { let t = Tail(); t.sent = sent; t.jumps = jumps; t.away = away; return t }
    func updateNSView(_ view: Tail, context: Context) {
        guard view.sent != sent || view.jumps != jumps else { return }
        view.sent = sent
        view.jumps = jumps
        DispatchQueue.main.async { view.jump() }
    }
}
