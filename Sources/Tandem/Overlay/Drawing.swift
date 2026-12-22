import AppKit
import SwiftUI
import TandemCore

/// How things look when drawn over someone's work: thin warm lines, words in the same serif as the replies,
/// and paper only where the screen is too busy to do without it.
enum Palette {
    static let accent = Color(nsColor: Look.tone(0xD97757))
    static let clay = RGB(hex: 0xD97757), ivory = RGB(hex: 0xFAF9F5), ink = RGB(hex: 0x141413), night = RGB(hex: 0x1F1E1D), quiet = RGB(hex: 0x87857C)
}

extension Color { init(_ c: RGB) { self.init(.sRGB, red: c.r, green: c.g, blue: c.b) } }

extension RGB {
    /// Mixed with another colour. 0 keeps this one.
    func mixed(_ o: RGB, _ k: Double) -> RGB { RGB(r + (o.r - r) * k, g + (o.g - g) * k, b + (o.b - b) * k) }
}

/// What words stand on. Over empty screen they need nothing. Otherwise they get a plate that stands out from what is behind it.
struct Tone: Equatable {
    /// What is behind is light.
    var light = true
    var bare = false
    var plate: RGB { light ? Palette.night : Palette.ivory }
    var words: RGB { bare == light ? Palette.ink : Palette.ivory }
}

/// How words are set in drawings, and how much room they take.
enum Words {
    enum Style { case write, note }
    static let pad = CGSize(width: 11, height: 6)
    /// Words grow a little on big displays, which are used from further away.
    static func scale(_ width: CGFloat) -> CGFloat { width > 1750 ? 1.15 : 1 }
    static func serif(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        let plain = NSFont.systemFont(ofSize: size, weight: weight)
        return plain.fontDescriptor.withDesign(.serif).flatMap { NSFont(descriptor: $0, size: size) } ?? plain
    }
    static func font(_ s: Style, _ k: CGFloat) -> NSFont { serif((s == .write ? 18 : 15) * k, .medium) }
    static func room(_ text: String, _ font: NSFont, within width: CGFloat) -> CGSize {
        let r = (text as NSString).boundingRect(with: CGSize(width: width, height: 3000), options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font])
        return CGSize(width: ceil(r.width) + 2, height: ceil(r.height))
    }
    static func size(_ text: String, _ s: Style, _ k: CGFloat) -> CGSize {
        // Short lines are quicker to read, so long text wraps into a block instead of a strip.
        let r = room(text, font(s, k), within: (s == .write ? 340 : 250) * k)
        return CGSize(width: r.width + pad.width * 2, height: r.height + pad.height * 2)
    }
}

// MARK: Cards

/// A card that stays put until it is changed, such as a scoreboard or a short list.
struct Pin: Equatable {
    let id = UUID()
    var place: PinPlace
    var text: String
    var points: [String] = []
    var color: RGB
    var area: CGRect
    var until: Date?
    var background: RGB?
    var tone = Tone()

    static func == (a: Pin, b: Pin) -> Bool {
        a.place == b.place && a.text == b.text && a.points == b.points && a.color == b.color && a.area == b.area && a.until == b.until && a.background == b.background && a.tone == b.tone
    }

    static let wide: CGFloat = 288
    var scale: CGFloat { Words.scale(area.width) }
    var size: CGSize {
        let k = scale
        if points.isEmpty {
            let w = Words.room(text, Words.serif(19 * k, .medium), within: 420 * k), clock: CGFloat = until == nil ? 0 : 66 * k
            return CGSize(width: w.width + clock + 58 * k, height: max(26 * k, w.height) + 18 * k)
        }
        let title = Words.room(text, Words.serif(16 * k, .semibold), within: (Self.wide - 64) * k).height
        return CGSize(width: Self.wide * k, height: points.reduce(title + 32 * k) { $0 + 8 * k + Words.room($1, Words.serif(14.5 * k), within: (Self.wide - 54) * k).height })
    }
    var rect: CGRect {
        let n = place.rawValue, s = size, a = area.insetBy(dx: 22, dy: 22)
        return CGRect(x: n.hasSuffix("left") ? a.minX : n.hasSuffix("right") ? a.maxX - s.width : a.midX - s.width / 2,
                      y: n.hasPrefix("top") ? a.minY + 22 : n.hasPrefix("bottom") ? a.maxY - s.height : a.midY - s.height / 2, width: s.width, height: s.height)
    }
}

/// A sheet with a soft edge.
struct Paper: View {
    let color: RGB
    var radius: CGFloat = 16
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous), dark = color.contrast(.paper) > 4
        shape.fill(Color(color)).overlay(shape.strokeBorder(dark ? .white.opacity(0.13) : .black.opacity(0.08)))
            .shadow(color: .black.opacity(0.08), radius: 2, y: 1).shadow(color: .black.opacity(0.15), radius: 16, y: 6)
    }
}

struct PinView: View {
    let pin: Pin
    let rect: CGRect
    var body: some View {
        let k = pin.scale, back = pin.background ?? pin.tone.plate, words = (pin.background == nil ? Palette.ivory : pin.color).readable(on: back)
        Group {
            if pin.points.isEmpty {
                HStack(spacing: 10 * k) {
                    if !pin.text.isEmpty { Text(pin.text) }
                    if let end = pin.until { Text(timerInterval: min(Date(), end)...end, countsDown: true).foregroundStyle(Color(back.contrast(Palette.clay) > 2.4 ? Palette.clay : words)) }
                }
                .font(Font(Words.serif(19 * k, .medium))).monospacedDigit().contentTransition(.numericText())
                .padding(.leading, 18 * k).frame(width: rect.width, height: rect.height, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 8 * k) {
                    Text(pin.text).font(Font(Words.serif(16 * k, .semibold))).padding(.trailing, 28 * k)
                    ForEach(Array(pin.points.enumerated()), id: \.offset) { _, line in Point(text: line, size: 14.5 * k) }
                }
                .padding(.horizontal, 18 * k).padding(.vertical, 16 * k).frame(width: rect.width, height: rect.height, alignment: .topLeading)
            }
        }
        .foregroundStyle(Color(words)).background(Paper(color: back)).offset(x: rect.minX, y: rect.minY).animation(.snappy, value: pin.text)
    }
}

struct Point: View {
    let text: String
    let size: CGFloat
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: size * 0.65) {
            Circle().fill(Palette.accent).frame(width: 5, height: 5).offset(y: -size * 0.22)
            Text(text).font(Font(Words.serif(size))).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Always there on anything that takes up room, so getting rid of it never has to be worked out.
struct CloseButton: View {
    let ink: RGB
    let hovered: Bool
    var label = "Close"
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Color(ink).opacity(hovered ? 1 : 0.55))
                .frame(width: 22, height: 22).background(Color(ink).opacity(hovered ? 0.16 : 0.07), in: Circle()).contentShape(Circle())
        }
        .buttonStyle(.plain).accessibilityLabel(label)
    }
}

// MARK: Diagrams

/// A small figure: a title, a diagram and a few notes under it, sized to what is on it.
struct Board: Equatable {
    let id = UUID()
    var title: String
    var area: CGRect
    /// Where the drawing goes.
    var inside: CGRect
    var noteTitle = ""
    var notes: [String] = []
    var dark = false
    var scale: CGFloat
    /// Points on it are given in units from its own corner, `unit` to one point of the screen.
    var zero = CGPoint.zero
    var unit: CGFloat = 1

    static let units = CGSize(width: 600, height: 360)
    var pad: CGFloat { 20 * scale }
    var top: CGFloat { title.isEmpty ? pad + 14 * scale : pad + 36 * scale }
    var paper: RGB { dark ? Palette.night : Palette.ivory }
    var ink: RGB { dark ? Palette.ivory : Palette.ink }

    func width(_ content: CGFloat) -> CGFloat {
        max(content, title.isEmpty ? 0 : Words.room(title, Words.serif(18 * scale, .semibold), within: 520 * scale).width + 34 * scale, notes.isEmpty ? 0 : 320 * scale) + pad * 2
    }
    func below(_ width: CGFloat) -> CGFloat {
        guard !notes.isEmpty else { return pad }
        let w = width - pad * 2 - 16 * scale
        return notes.reduce(pad + 18 * scale + (noteTitle.isEmpty ? 0 : 24 * scale)) { $0 + 7 * scale + Words.room($1, Words.serif(14 * scale), within: w).height }
    }
    func size(_ content: CGSize) -> CGSize { let w = width(content.width); return CGSize(width: w, height: top + content.height + below(w)) }
}

struct BoardView: View {
    let board: Board
    let area: CGRect
    var body: some View {
        let k = board.scale
        VStack(alignment: .leading, spacing: 0) {
            if !board.title.isEmpty {
                Text(board.title).font(Font(Words.serif(18 * k, .semibold))).lineLimit(1).minimumScaleFactor(0.6).padding(.trailing, 28 * k)
            }
            Spacer(minLength: 0)
            if !board.notes.isEmpty {
                VStack(alignment: .leading, spacing: 7 * k) {
                    Rectangle().fill(Color(board.ink).opacity(0.1)).frame(height: 1).padding(.bottom, 4 * k)
                    if !board.noteTitle.isEmpty { Text(board.noteTitle).font(Font(Words.serif(14 * k, .semibold))) }
                    ForEach(Array(board.notes.enumerated()), id: \.offset) { _, n in Point(text: n, size: 14 * k) }
                }
            }
        }
        .foregroundStyle(Color(board.ink)).padding(board.pad)
        .frame(width: area.width, height: area.height, alignment: .topLeading)
        .background(Paper(color: board.paper, radius: 20)).offset(x: area.minX, y: area.minY)
    }
}

/// A picture made of many drawings that belong together. `paper` puts a sheet behind it.
struct Sketch: Identifiable, Equatable {
    let id = UUID()
    var name: String
    /// The room it takes, with its margin.
    var rect: CGRect
    var paper: Bool
    /// The square it is drawn in, where 0,0 is on the screen, and how many points one unit is. Kept so it can be added to later.
    let canvas: CGRect
    var zero: CGPoint
    var unit: CGFloat
    /// From an earlier request.
    var settled = false

    init(name: String, rect: CGRect, paper: Bool) {
        self.name = name; self.rect = rect; self.paper = paper; canvas = rect
        zero = CGPoint(x: rect.minX + rect.width * 0.07, y: rect.minY + rect.height * 0.07)
        unit = rect.width * 0.86 / 400
    }
}

// MARK: One drawing

struct MarkView: View {
    enum Place { case screen, sketch, board(dark: Bool) }
    let mark: Mark
    let rect: CGRect
    let points: [CGPoint]
    let bounds: CGSize
    let place: Place
    let animate: Bool
    @Environment(\.accessibilityReduceMotion) private var still

    private var onScreen: Bool { if case .screen = place { return true }; return false }
    private var inSketch: Bool { if case .sketch = place { return true }; return false }
    private var night: Bool { if case .board(true) = place { return true }; return false }
    private var paper: RGB { night ? Palette.night : Palette.ivory }

    var body: some View {
        // Slow movement needs few frames.
        Clock(born: mark.born, life: mark.delay + (isStep ? InkStep.life : mark.pool ? BarPool.life(points.count) : mark.carried != nil ? 2 : max(0.4, Poured.rest(time))), rate: isStep ? 30 : 60, animate: animate && !still) { t in
            ZStack(alignment: .topLeading) { drawing(t - mark.delay); words(t - mark.delay) }
        }
        .accessibilityElement(children: .combine)
    }

    static let chartTime = 0.8
    private var onBoard: Bool { if case .board = place { return true }; return false }
    /// A named shape in a diagram.
    private var isStep: Bool { onBoard && (mark.kind == .rect || mark.kind == .oval) && !mark.text.isEmpty }
    /// How long the pen takes.
    private var time: Double {
        if onBoard, mark.straight { return Self.chartTime }
        if onBoard, mark.pointed || mark.step != nil { return 0.4 }
        switch mark.kind {
        case .circle, .box: return 0.8
        case .underline, .arrow: return 0.6
        case nil: return min(0.6, 0.18 + Double(points.count) * 0.015)
        default: return 0.34
        }
    }

    /// Things that are not drawn with a pen fade or slide in.
    private func arrived(_ t: Double) -> CGFloat { CGFloat(Wet.out(t / 0.34)) }

    @ViewBuilder private func drawing(_ t: Double) -> some View {
        switch mark.kind {
        case .oval where isStep, .rect where isStep:
            InkStep(rect: rect, text: mark.text, scale: mark.scale, color: mark.color, round: mark.kind == .oval, t: t, seed: seed)
        case .circle: ink(Ring(rect: rect, gap: mark.gap).path(in: .zero), t)
        case .box: ink(Path(roundedRect: rect.insetBy(dx: -6, dy: -6), cornerRadius: 9, style: .continuous), t)
        case .underline: ink(Path { p in
            // A pen never goes quite straight.
            p.move(to: CGPoint(x: rect.minX, y: rect.maxY + 5))
            p.addCurve(to: CGPoint(x: rect.maxX, y: rect.maxY + 4), control1: CGPoint(x: rect.minX + rect.width * 0.35, y: rect.maxY + 2),
                       control2: CGPoint(x: rect.minX + rect.width * 0.7, y: rect.maxY + 7))
        }, t)
        case .highlight:
            RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color(mark.color).opacity(0.3))
                .frame(width: (rect.width + 10) * arrived(t), height: rect.height + 6).offset(x: rect.minX - 5, y: rect.minY - 3)
        case .arrow:
            let e = Arrow.ends(rect, in: CGRect(origin: .zero, size: bounds))
            ink(Arrow(tip: e.tip, tail: e.tail, bend: CGPoint(x: (e.tip.x + e.tail.x) / 2, y: e.tip.y)).path(in: .zero), t)
        case .oval: solid(Hand.oval(rect, seed: seed), t)
        case .rect: solid(inSketch ? Hand.box(rect, seed: seed) : Path(roundedRect: rect, cornerRadius: min(12, rect.height / 3), style: .continuous), t)
        case .tag:
            Text(mark.text).font(Font(Words.serif(15 * mark.scale, .semibold))).foregroundStyle(Color(mark.tone.words)).lineLimit(1).fixedSize()
                .padding(.horizontal, 12).padding(.vertical, 5).background(Paper(color: mark.tone.plate, radius: 14))
                .position(x: rect.midX, y: max(22, rect.minY - (mark.anchor == nil ? 0 : rect.height * 0.35) - 20)).opacity(Double(arrived(t)))
        case .note, .write: EmptyView()
        case nil:
            if mark.pool { BarPool(points: points, width: mark.width, color: mark.color, t: t) }
            else if mark.dot, let p = points.first {
                let r = mark.width / 2 * Wet.spring(t)
                Circle().fill(Color(mark.color)).frame(width: r * 2, height: r * 2).position(p)
            } else if mark.filled { solid(Smooth(points: points, closed: true).path(in: .zero), t) }
            else if onBoard, mark.pointed, points.count > 1 {
                // A bead at the end shows which way it goes.
                Poured(path: Smooth(points: points).path(in: .zero), color: Color(night ? Palette.ivory : Palette.ink), width: mark.width, t: t, time: time, keepsBead: true)
            } else if mark.pointed, points.count > 1 { ink(Arrow(tip: points[points.count - 1], tail: points[0], bend: points.count > 2 ? points[1] : nil).path(in: .zero), t) }
            else if mark.straight { ink(Path { $0.addLines(points) }, t) }
            else { ink(Smooth(points: points).path(in: .zero), t) }
        }
    }

    /// The same drawing always wobbles the same way.
    private var seed: Double { Double(rect.width * 0.37 + rect.height * 0.71).truncatingRemainder(dividingBy: 6.28) + Double(mark.text.unicodeScalars.reduce(0) { ($0 + Int($1.value)) % 97 }) * 1.7 }

    /// A soft light edge keeps a line visible on anything dark or busy, and disappears on white.
    @ViewBuilder private func ink(_ path: Path, _ t: Double) -> some View {
        let color = Color(!onScreen && mark.color.contrast(paper) < 1.35 ? Palette.quiet : mark.color)
        if inSketch {
            path.trimmedPath(from: 0, to: Wet.out(t / time, 2)).stroke(color, style: StrokeStyle(lineWidth: mark.width, lineCap: .round, lineJoin: .round))
        } else {
            Poured(path: path, color: color, width: mark.width * (onScreen ? 4 / 3 : 1) * (mark.kind == .circle ? min(1.6, max(1, rect.height / 40)) : 1), t: t, time: time, halo: onScreen, bead: mark.step == nil)
        }
    }

    /// In a sketch, flat colour with an ink outline, like a picture book. In a diagram, a light tint with an edge of the same colour.
    private func solid(_ s: Path, _ t: Double) -> some View {
        let plain = mark.color.contrast(paper) < 1.2
        let fill = inSketch ? mark.color : mark.color.mixed(paper, plain ? 0 : night ? 0.72 : 0.8)
        let edge = inSketch ? Palette.ink : plain ? Palette.quiet : mark.color
        return s.fill(Color(fill))
            .overlay(s.stroke(Color(edge), style: StrokeStyle(lineWidth: inSketch ? max(1.4, mark.width * 0.62) : 1.4, lineCap: .round, lineJoin: .round)))
            .shadow(color: .black.opacity(onScreen ? 0.18 : 0), radius: 6, y: 2)
            .overlay(alignment: .topLeading) {
                if !mark.text.isEmpty, mark.kind != nil {
                    Text(mark.text).font(Font(Words.serif(15 * mark.scale, .medium))).foregroundStyle(Color((night ? Palette.ivory : Palette.ink).readable(on: fill)))
                        .multilineTextAlignment(.center).minimumScaleFactor(0.6).padding(.horizontal, mark.kind == .oval ? rect.width * 0.12 : 8).padding(.vertical, 4)
                        .frame(width: rect.width, height: rect.height).offset(x: rect.minX, y: rect.minY)
                }
            }
            .opacity(Double(arrived(t)))
    }

    @ViewBuilder private func words(_ t: Double) -> some View {
        if let l = mark.label, !mark.text.isEmpty {
            let bare = !onScreen && mark.background == nil || onScreen && mark.tone.bare && mark.background == nil
            let back = mark.background ?? mark.tone.plate
            let color = mark.background != nil ? mark.color.readable(on: back) : onScreen ? mark.tone.words : night ? Palette.ivory : Palette.ink
            let glow = Color(color.contrast(.paper) > 4 ? RGB.paper : Palette.ink)
            Text(mark.text).font(Font(Words.font(mark.kind == .write ? .write : .note, mark.scale))).foregroundStyle(Color(color))
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                .shadow(color: glow.opacity(bare && onScreen ? 0.9 : 0), radius: 1.5).shadow(color: glow.opacity(bare && onScreen ? 0.6 : 0), radius: 4)
                .padding(.horizontal, Words.pad.width).padding(.vertical, Words.pad.height)
                .frame(width: l.width, height: l.height, alignment: .leading)
                .background { if !bare { Paper(color: back, radius: 12) } }
                .offset(x: rect.minX + l.minX, y: rect.minY + l.minY + (mark.carried ?? 0) * (1 - (t < 2 ? BarPool.rise(t + 0.2) : 1))).opacity(Double(arrived(t)))
        }
    }
}

// MARK: Shapes

/// Shapes with a slight unevenness, as if drawn by a steady hand.
enum Hand {
    static func oval(_ r: CGRect, seed: Double) -> Path {
        curve((0..<36).map { i in
            let a = Double(i) / 36 * 2 * .pi, k = 1 + 0.011 * sin(a * 2 + seed) + 0.007 * sin(a * 3 + seed * 2)
            return CGPoint(x: r.midX + cos(a) * r.width / 2 * k, y: r.midY + sin(a) * r.height / 2 * k)
        })
    }

    static func box(_ r: CGRect, seed: Double) -> Path {
        let c = min(r.width, r.height) * 0.07, d = min(2.5, min(r.width, r.height) * 0.014)
        func off(_ i: Double) -> CGFloat { d * CGFloat(sin(seed + i * 2.3)) }
        return Path { p in
            p.move(to: CGPoint(x: r.minX + c, y: r.minY + off(1)))
            p.addQuadCurve(to: CGPoint(x: r.maxX - c, y: r.minY + off(2)), control: CGPoint(x: r.midX, y: r.minY + off(3)))
            p.addQuadCurve(to: CGPoint(x: r.maxX + off(4), y: r.minY + c), control: CGPoint(x: r.maxX, y: r.minY))
            p.addQuadCurve(to: CGPoint(x: r.maxX + off(5), y: r.maxY - c), control: CGPoint(x: r.maxX + off(6), y: r.midY))
            p.addQuadCurve(to: CGPoint(x: r.maxX - c, y: r.maxY + off(7)), control: CGPoint(x: r.maxX, y: r.maxY))
            p.addQuadCurve(to: CGPoint(x: r.minX + c, y: r.maxY + off(8)), control: CGPoint(x: r.midX, y: r.maxY + off(9)))
            p.addQuadCurve(to: CGPoint(x: r.minX + off(10), y: r.maxY - c), control: CGPoint(x: r.minX, y: r.maxY))
            p.addQuadCurve(to: CGPoint(x: r.minX + off(11), y: r.minY + c), control: CGPoint(x: r.minX + off(12), y: r.midY))
            p.addQuadCurve(to: CGPoint(x: r.minX + c, y: r.minY + off(1)), control: CGPoint(x: r.minX, y: r.minY))
            p.closeSubpath()
        }
    }

    private static func curve(_ points: [CGPoint]) -> Path { Smooth(points: points, closed: true).path(in: .zero) }
}

/// A curve through the points. Two points, or a sharp zigzag of a few, stay straight.
struct Smooth: Shape {
    let points: [CGPoint]
    var closed = false
    func path(in _: CGRect) -> Path {
        Path { p in
            guard let first = points.first else { return }
            p.move(to: first)
            guard points.count > 4 else { p.addLines(points); if closed { p.closeSubpath() }; return }
            let n = points.count
            for i in 0..<(closed ? n : n - 1) {
                let a = closed ? points[(i + n - 1) % n] : points[max(i - 1, 0)], b = points[i]
                let c = points[(i + 1) % n], d = closed ? points[(i + 2) % n] : points[min(i + 2, n - 1)]
                p.addCurve(to: c, control1: CGPoint(x: b.x + (c.x - a.x) / 6, y: b.y + (c.y - a.y) / 6),
                           control2: CGPoint(x: c.x - (d.x - b.x) / 6, y: c.y - (d.y - b.y) / 6))
            }
            if closed { p.closeSubpath() }
        }
    }
}

/// A loose oval, as a brush would do it: it starts at the upper left, goes round once and passes its own start a little higher.
struct Ring: Shape {
    let rect: CGRect
    /// How far away the nearest thing above or below is, so the line does not run through its words.
    var gap: CGFloat?

    static func points(_ rect: CGRect, gap: CGFloat? = nil) -> [CGPoint] {
        // Long rows get less extra width, or the oval would run far past them.
        let long = rect.width > rect.height * 2.4
        let rx = rect.width / 2 + (long ? max(12, rect.height * 0.7) : max(8, rect.width * 0.16))
        let ry = rect.height / 2 + min(long ? max(7, rect.height * 0.32) : max(7, rect.height * 0.2), max(4, (gap ?? 1000) + 1))
        // The ends of a long row stay inside only if the oval is a little squarer.
        let square = long ? min(3.4, 2 + (rect.width / max(1, rect.height) - 2.4) * 0.11) : 2
        func bend(_ v: Double) -> Double { pow(abs(v), 2 / square) * (v < 0 ? -1 : 1) }
        let lift = ry * 0.11, n = 140
        return (0...n).map { i in
            let s = Double(i) / Double(n), a = -2.6 + 2 * .pi * 1.08 * s
            return CGPoint(x: rect.midX + bend(cos(a)) * rx * (1 + 0.035 * sin(Double(i) / 9)),
                           y: rect.midY + bend(sin(a)) * ry * (1 + 0.05 * cos(Double(i) / 13)) - lift * s)
        }
    }

    /// Everything the line touches.
    static func bounds(_ rect: CGRect, gap: CGFloat? = nil) -> CGRect {
        points(rect, gap: gap).reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }.insetBy(dx: -3.5, dy: -3.5)
    }

    func path(in _: CGRect) -> Path { Smooth(points: Self.points(rect, gap: gap)).path(in: .zero) }
}

struct Arrow: Shape {
    let tip: CGPoint, tail: CGPoint
    var bend: CGPoint?

    /// Comes in from the side with more room.
    static func ends(_ r: CGRect, in area: CGRect) -> (tip: CGPoint, tail: CGPoint) {
        let left = r.midX > area.midX, up = r.minY > area.minY + 130
        let tip = CGPoint(x: left ? r.minX - 8 : r.maxX + 8, y: r.midY)
        return (tip, CGPoint(x: tip.x + (left ? -78 : 78), y: tip.y + (up ? -48 : 48)))
    }

    func path(in _: CGRect) -> Path {
        Path { p in
            let c = bend ?? CGPoint(x: (tip.x + tail.x) / 2, y: (tip.y + tail.y) / 2), a = atan2(tip.y - c.y, tip.x - c.x)
            let head = min(10, max(6, hypot(tip.x - tail.x, tip.y - tail.y) * 0.3))
            p.move(to: tail)
            p.addQuadCurve(to: tip, control: c)
            p.move(to: CGPoint(x: tip.x + cos(a + 2.5) * head, y: tip.y + sin(a + 2.5) * head))
            p.addLine(to: tip)
            p.addLine(to: CGPoint(x: tip.x + cos(a - 2.5) * head, y: tip.y + sin(a - 2.5) * head))
        }
    }
}
