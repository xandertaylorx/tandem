import AppKit
import SwiftUI
import TandemCore

private struct ColumnKey: EnvironmentKey { static let defaultValue: CGFloat = 680 }
extension EnvironmentValues {
    /// How wide the conversation is.
    var column: CGFloat { get { self[ColumnKey.self] } set { self[ColumnKey.self] = newValue } }
}

// MARK: Drawings

/// A chart, diagram or picture in a reply. It fills out from a drop while it is being written, then draws itself in.
struct DrawingCard: View, Equatable {
    let source: String
    let ready: Bool
    let fresh: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.column) private var column
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var born = Date()
    @State private var over = false

    nonisolated static func == (a: DrawingCard, b: DrawingCard) -> Bool { a.ready == b.ready && a.fresh == b.fresh && (a.source == b.source || !a.ready) }

    var body: some View {
        let drawn = ready ? Drawn.of(source, dark: scheme == .dark, fresh: fresh) : nil
        Group {
            if ready, drawn == nil { CodeBox(language: "", code: source) } else {
                content(drawn)
                    .background(Swell(color: drawn.map { Color($0.paper) } ?? Look.surface, born: fresh ? born : .distantPast, corner: 20))
                    .overlay(alignment: .topTrailing) {
                        if let drawn {
                            Button { copy(drawn) } label: { Image(systemName: copied ? "checkmark" : "doc.on.doc").font(.system(size: 11)).foregroundStyle(Color(drawn.board?.ink ?? Palette.ink).opacity(0.65)).frame(width: 26, height: 26).contentShape(Circle()) }
                                .buttonStyle(.plain).padding(9).opacity(over || copied ? 1 : 0).help("Copy as a picture").accessibilityLabel("Copy as a picture")
                        }
                    }
                    .onHover { over = $0 }
            }
        }
        .padding(.vertical, 4)
        .animation(still ? nil : .spring(duration: 0.5, bounce: 0.18), value: ready)
    }

    @ViewBuilder private func content(_ drawn: Drawn?) -> some View {
        if let drawn {
            let size = drawn.area.size, k = min(1, column / max(1, size.width))
            DrawnView(drawn: drawn, animate: fresh && !still).scaleEffect(k, anchor: .topLeading)
                .frame(width: size.width * k, height: size.height * k, alignment: .topLeading)
                .transition(.identity).accessibilityElement(children: .ignore).accessibilityLabel("Drawing: \(drawn.title). \(source.replacingOccurrences(of: "\n", with: ". "))")
        } else {
            HStack(spacing: 2) {
                Simmer(radius: 7)
                Text("Drawing").font(Look.words(15)).foregroundStyle(Look.quiet)
            }.padding(.leading, 8).padding(.trailing, 22).frame(height: 64).transition(.identity)
        }
    }

    @State private var copied = false
    private func copy(_ d: Drawn) {
        let r = ImageRenderer(content: DrawnView(drawn: d, animate: false).background(Color(d.paper)))
        r.scale = 2
        guard let i = r.nsImage else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([i])
        copied = true
        Task { try? await Task.sleep(for: .seconds(1.4)); copied = false }
    }
}

// MARK: Sending

/// The send button. A small drop runs in from the words and swells into it as soon as there is something to send.
struct SendDrop: View {
    let full: Bool
    @State private var changed = Date.distantPast
    @Environment(\.accessibilityReduceMotion) private var still
    private static let life = 0.8, side: CGFloat = 76

    var body: some View {
        ZStack {
            Circle().fill(Look.wash).frame(width: 30, height: 30)
            Clock(born: changed, life: Self.life, animate: !still) { t in
                if full, t >= Self.life { Circle().fill(Look.accent).frame(width: 30, height: 30) } else { Liquid(parts: parts(t), color: Look.accent, softness: 3.5) }
            }.frame(width: Self.side, height: Self.side)
            Image(systemName: "arrow.up").font(.system(size: 13, weight: .semibold)).foregroundStyle(full ? Look.surface : Look.quiet)
        }
        .frame(width: 30, height: 30).contentShape(Circle())
        .onChange(of: full) { changed = Date() }
    }

    private func parts(_ t: Double) -> [Liquid.Part] {
        let c = Self.side / 2
        guard full else {
            let k = CGFloat(1 - Wet.out(t / 0.25))
            return [.drop(CGPoint(x: c, y: c), 15 * k)]
        }
        let k = CGFloat(Wet.spring(t * 1.2)), run = CGFloat(Wet.out(t / 0.34)), from = CGPoint(x: c - 30 * (1 - run), y: c + 3 * (1 - run))
        return [.drop(CGPoint(x: c, y: c), 15 * k), .neck(from, CGPoint(x: c, y: c), 5 * (1 - run * 0.4), 7 * run)]
    }
}

/// Back to the newest words. It drips off the message box when you scroll away from them.
struct JumpDrop: View {
    let action: () -> Void
    @State private var born = Date()
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        Button(action: action) {
            ZStack {
                Clock(born: born, life: 0.8, animate: !still) { t in
                    let k = CGFloat(Wet.spring(t * 1.1)), run = CGFloat(Wet.out(t / 0.3)), gone = CGFloat(Wet.ramp(t, 0.14, 0.36)), c: CGFloat = 45
                    Liquid(parts: [.drop(CGPoint(x: c, y: c + 32 * (1 - run)), 16 * max(0.4, k)), .neck(CGPoint(x: c, y: c + 44), CGPoint(x: c, y: c + 32 * (1 - run)), 9 * (1 - gone), 8 * (1 - gone))],
                           color: Look.said, softness: 5 * (1 - Wet.ramp(t, 0.3, 0.7)) + 0.3)
                }.frame(width: 90, height: 90)
                Image(systemName: "arrow.down").font(.system(size: 12, weight: .semibold)).foregroundStyle(Look.text)
            }.frame(width: 32, height: 32).contentShape(Circle())
        }.buttonStyle(.plain).help("Go to the newest").accessibilityLabel("Go to the newest message")
    }
}

// MARK: Starting

/// Something to begin with. Choosing one writes it in the message box, where it can be changed before it is sent.
struct Idea: Identifiable {
    let icon: String, name: String, words: String
    var id: String { name }
    static let all = [
        Idea(icon: "chart.pie", name: "Chart a budget", words: "Make a pie chart of my month: rent £900, food £300, travel £120, fun £85."),
        Idea(icon: "arrow.triangle.2.circlepath", name: "Explain something", words: "Draw the water cycle and explain it simply."),
        Idea(icon: "map", name: "Plan a trip", words: "Make a mind map for a weekend in Lisbon."),
        Idea(icon: "folder", name: "Work on a project", words: "Go to my project and "),
    ]
}

struct IdeaDrop: View {
    let idea: Idea
    let born: Date
    let delay: Double
    let action: () -> Void
    @State private var over = false
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: idea.icon).font(.system(size: 12)).foregroundStyle(Look.accent)
                Text(idea.name).font(.system(size: 13)).foregroundStyle(Look.text).fixedSize()
            }
            .padding(.horizontal, 14).frame(height: 34)
            .modifier(Filling(born: born, delay: delay, over: over, still: still))
            .contentShape(Capsule())
        }.buttonStyle(.plain).onHover { over = $0 }
    }

    /// Falls from the mark as a drop and spreads out behind its words.
    private struct Filling: ViewModifier {
        let born: Date, delay: Double, over: Bool, still: Bool
        func body(content: Content) -> some View {
            Clock(born: born, life: delay + 0.9, animate: !still) { t in
                let t = t - delay
                content.opacity(Wet.ramp(t, 0.14, 0.4)).background {
                    GeometryReader { g in
                        let w = g.size.width, h = g.size.height, m: CGFloat = 40
                        if t >= 0.9 { Capsule().fill(over ? Look.said : Look.pill) } else if t > 0 {
                            let k = CGFloat(Wet.spring(t * 1.15)), fall = CGFloat(Wet.out(t / 0.26)), bw = max(h * 0.7, w * k)
                            Liquid(parts: [.box(CGRect(x: m + (w - bw) / 2, y: m - 26 * (1 - fall), width: bw, height: h), h / 2)], color: Look.pill, softness: 5 * (1 - Wet.ramp(t, 0.35, 0.8)) + 0.3)
                                .frame(width: w + m * 2, height: h + m * 2).offset(x: -m, y: -m)
                        }
                    }
                }
            }
        }
    }
}
