import SwiftUI
import TandemCore

/// A finished drawing for showing inside a page. The same commands are laid out and drawn by the same code as on the
/// screen, so whatever changes there changes here too.
@MainActor
struct Drawn {
    let board: Board?
    let marks: [Mark]
    /// The room it takes, in the coordinates of its marks.
    let area: CGRect
    let title: String
    let dark: Bool
    /// A picture is always on light paper, because it is outlined in ink.
    var paper: RGB { board?.paper ?? Palette.ivory }

    private struct Key: Hashable { let text: String, dark: Bool }
    private static var kept: [Key: Drawn?] = [:]

    /// Whether a block of code is one of these.
    static func draws(_ language: String) -> Bool { ["draw", "drawing", "chart", "diagram", "sketch", "board", "figure"].contains(language.lowercased()) }

    /// Laid out once. `fresh` lets it draw itself in; otherwise it is there already.
    static func of(_ text: String, dark: Bool, fresh: Bool) -> Drawn? {
        let key = Key(text: text, dark: dark)
        if let d = kept[key] { return d }
        if kept.count > 80 { kept.removeAll() }
        let other = kept[Key(text: text, dark: !dark)] != nil
        let d = make(text, dark: dark, born: fresh && !other ? Date() : .distantPast)
        kept[key] = .some(d)
        return d
    }

    static func make(_ text: String, dark: Bool, born: Date) -> Drawn? {
        let o = Overlay(ax: AXReader(), stream: ScreenStream(), hidden: true)
        // The same room every time, so a drawing does not depend on the display.
        let b = CGRect(x: 0, y: 0, width: 1440, height: 1000)
        o.page = b
        let map = ScreenMap(app: "", window: "", display: b, size: b.size, elements: [])
        func board(_ title: String) { o.board(title, in: b, on: b, nil); o.model.board?.dark = dark }
        func need() { if o.model.board == nil { o.endSketch(); board("") } }
        // Shapes go on the picture if there is one.
        func shapes() { if o.model.sketches.isEmpty { need() } }
        for line in text.split(whereSeparator: \.isNewline) {
            let line = line.trimmingCharacters(in: .whitespaces)
            let named = line.lowercased().hasPrefix("title ") ? "board " + line.dropFirst(6) : line
            guard let c = CommandParser.parse(named) else { continue }
            switch c {
            case .board(let title): if o.model.board == nil, o.model.sketches.isEmpty { board(title) }
            case .sketch(let name): if o.model.board == nil, o.model.sketches.isEmpty { o.sketch(name, in: b, on: b, nil) }
            case .flow(let names, let kind): need(); o.flow(names, kind)
            case .chart(let points, let bars): need(); o.chart(points, bars: bars)
            case .figure(let f): need(); o.figure(f)
            case .cells(let rows): need(); o.cells(rows)
            case .card(let place, let lines): need(); o.card(place, lines, in: b)
            case .color(let name, let back): o.color(name, back)
            case .pen(let w): o.width = w
            case .line(let points): shapes(); o.line(points.map { o.place($0, map) })
            case .area(let points): shapes(); o.line(points.map { o.place($0, map) }, filled: true)
            case .link(let from, let to, let label): o.link(from, to, label)
            case .mark(let kind, .rect(let r), let label) where !kind.points: shapes(); o.add(kind, at: o.place(r, map), anchor: nil, text: label)
            case .mark(let kind, .point(let p), let label) where !kind.points: shapes(); o.add(kind, at: CGRect(origin: o.place(p, map), size: .zero), anchor: nil, text: label)
            default: break
            }
        }
        guard o.endSketch() else { return nil }
        var marks = o.model.marks.filter { !$0.hidden && $0.sketch != nil }
        for i in marks.indices { marks[i].born = born }
        if let b = o.model.board {
            return marks.isEmpty && b.notes.isEmpty ? nil : Drawn(board: b, marks: marks, area: b.area, title: b.title, dark: dark)
        }
        guard let s = o.model.sketches.last, !marks.isEmpty else { return nil }
        return Drawn(board: nil, marks: marks, area: s.rect, title: s.name, dark: dark)
    }
}

struct DrawnView: View {
    let drawn: Drawn
    var animate = true
    var body: some View {
        let a = drawn.area
        ZStack(alignment: .topLeading) {
            if let b = drawn.board { BoardView(board: b, area: CGRect(origin: .zero, size: a.size), paper: false) }
            ForEach(drawn.marks) { m in
                MarkView(mark: m, rect: m.rect.offsetBy(dx: -a.minX, dy: -a.minY), points: m.points.map { CGPoint(x: $0.x - a.minX, y: $0.y - a.minY) },
                         bounds: a.size, place: drawn.board == nil ? .sketch : .board(dark: drawn.dark), animate: animate)
            }
        }
        .frame(width: a.width, height: a.height, alignment: .topLeading)
    }
}
