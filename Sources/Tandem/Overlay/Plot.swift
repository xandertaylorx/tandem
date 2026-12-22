import SwiftUI
import TandemCore

/// A whole chart or figure: one drawing on one clock, so its parts always move together. Places are measured from its own corner.
struct Plot: Equatable {
    struct Word: Equatable {
        let text: String
        /// Where it stands, and which side of it is there: 0 is its left edge, 0.5 its middle, 1 its right edge.
        let at: CGPoint, side: CGFloat
        var size: CGFloat, bold = false, faint = false
        var on: RGB?
        var delay = 0.0
        /// The bar it rides up on: how tall that is, and when it starts.
        var ride: CGFloat = 0, from = 0.0

        /// The room it takes.
        var box: CGRect {
            let r = Plot.room(text, size, bold)
            return CGRect(x: at.x - r.width * side, y: at.y - r.height / 2, width: r.width, height: r.height)
        }
    }

    enum Shape: Equatable {
        /// A thin straight line, for axes and columns.
        case rule(CGPoint, CGPoint, Double)
        case line([CGPoint], RGB, CGFloat, curved: Bool)
        case dot(CGPoint, CGFloat, RGB)
        /// Grows from one of its sides.
        case bar(CGRect, RGB, CGFloat, from: UnitPoint)
        /// Middle, radius, hole, and where it starts and ends in turns from the top.
        case slice(CGPoint, CGFloat, CGFloat, Double, Double, RGB)
        case disc(CGPoint, CGFloat, RGB)
    }
    struct Part: Equatable { let shape: Shape; var delay = 0.0; var time = 0.8 }

    /// The tops of bars that rise out of one pool, then a point on the zero line.
    var pool: [CGPoint] = [], thick: CGFloat = 0
    var parts: [Part] = []
    var words: [Word] = []
    var size = CGSize.zero
    /// Worked out once, as it is asked for on every frame.
    private(set) var life = 0.0

    mutating func finish() {
        life = max(pool.isEmpty ? 0 : BarPool.life(pool.count), parts.map { $0.delay + $0.time + 0.9 }.max() ?? 0, words.map { max($0.delay + 0.4, $0.ride == 0 ? 0 : $0.from + 2) }.max() ?? 0)
    }

    static func font(_ size: CGFloat, _ bold: Bool) -> NSFont { Words.serif(size, bold ? .semibold : .medium) }
    static func room(_ s: String, _ size: CGFloat, _ bold: Bool = false) -> CGSize {
        let r = (s as NSString).size(withAttributes: [.font: font(size, bold)])
        return CGSize(width: ceil(r.width), height: ceil(r.height))
    }
    /// Broken into lines no wider than this. A word that is wider on its own keeps its own line.
    static func wrap(_ s: String, _ size: CGFloat, _ bold: Bool = false, within width: CGFloat) -> [String] {
        var out: [String] = []
        for w in s.split(separator: " ").map(String.init) {
            if let last = out.last, room(last + " " + w, size, bold).width <= width { out[out.count - 1] = last + " " + w } else { out.append(w) }
        }
        return out.isEmpty ? [""] : out
    }

    /// Colours that can be told apart, also by people who are colour blind, on light paper and on dark. What is left over is grey.
    static let colors = [Palette.clay, RGB(hex: 0x3E7CB8), RGB(hex: 0x6E9445), RGB(hex: 0x8E62A8), RGB(hex: 0xC2922A)]
    static func color(_ i: Int) -> RGB { i < colors.count ? colors[i] : Palette.quiet }

    /// Puts several lines of words one under the other. Returns the bottom.
    @discardableResult mutating func write(_ lines: [String], _ top: CGPoint, side: CGFloat, size: CGFloat, bold: Bool = false, faint: Bool = false, delay: Double) -> CGFloat {
        let h = size * 1.3
        for (i, l) in lines.enumerated() { words.append(Word(text: l, at: CGPoint(x: top.x, y: top.y + h * (CGFloat(i) + 0.5)), side: side, size: size, bold: bold, faint: faint, delay: delay)) }
        return top.y + h * CGFloat(lines.count)
    }
    mutating func add(_ s: Shape, _ delay: Double = 0, time: Double = 0.8) { parts.append(Part(shape: s, delay: delay, time: time)) }
}

struct PlotView: View {
    let plot: Plot
    let origin: CGPoint
    let night: Bool
    let color: RGB
    let t: Double
    private static let room: CGFloat = 40

    var body: some View {
        ZStack(alignment: .topLeading) {
            if !plot.pool.isEmpty {
                BarPool(points: plot.pool.map { CGPoint(x: $0.x + origin.x, y: $0.y + origin.y) }, width: plot.thick, color: color, t: t)
            }
            Canvas { g, _ in
                g.translateBy(x: Self.room, y: Self.room)
                for p in plot.parts { draw(p, g) }
                for w in plot.words { write(w, g) }
            }
            .frame(width: plot.size.width + Self.room * 2, height: plot.size.height + Self.room * 2)
            .offset(x: origin.x - Self.room, y: origin.y - Self.room)
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    private var ink: RGB { night ? Palette.ivory : Palette.ink }
    private var paper: RGB { night ? Palette.night : Palette.ivory }

    private func write(_ w: Plot.Word, _ g: GraphicsContext) {
        let k = Wet.out((t - w.delay) / 0.34)
        guard k > 0 else { return }
        var c = g
        c.opacity = k
        let up = w.ride == 0 ? 0 : w.ride * CGFloat(1 - (t - w.from < 2 ? BarPool.rise(t - w.from) : 1))
        let color = w.on ?? (w.faint ? ink.mixed(paper, night ? 0.38 : 0.42) : ink)
        c.draw(Text(w.text).font(Font(Plot.font(w.size, w.bold))).foregroundColor(Color(color)), at: CGPoint(x: w.at.x, y: w.at.y + up), anchor: UnitPoint(x: w.side, y: 0.5))
    }

    private func draw(_ p: Plot.Part, _ g: GraphicsContext) {
        let t = t - p.delay
        guard t > 0 else { return }
        let grown = t > p.time + 0.8 ? 1 : Wet.spring(t)
        switch p.shape {
        case .rule(let a, let b, let width):
            let k = Wet.pen(t / p.time)
            g.stroke(Path { $0.move(to: a); $0.addLine(to: CGPoint(x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k)) },
                     with: .color(Color(Palette.quiet.mixed(paper, width < 1 ? 0.55 : 0.15))), lineWidth: width)
        case .line(let points, let color, let width, let curved):
            let path = curved ? Smooth(points: points).path(in: .zero) : Path { $0.addLines(points) }
            let k = Wet.pen(t / p.time), drawn = k >= 1 ? path : path.trimmedPath(from: 0, to: k), sunk = Wet.ramp(t, p.time, p.time + 0.25)
            g.stroke(drawn, with: .color(Color(color)), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
            // A bead of ink runs ahead, and sinks in where it stops.
            if sunk < 1, let tip = drawn.currentPoint { g.fill(circle(tip, width * (0.5 + 0.9 * (1 - sunk))), with: .color(Color(color))) }
        case .dot(let c, let r, let color):
            g.fill(circle(c, (r + 2) * grown), with: .color(Color(paper)))
            g.fill(circle(c, r * grown), with: .color(Color(color)))
        case .bar(let r, let color, let corner, let from):
            // Goes a little too far, like the drops, but never out past its own end by much.
            let k = CGFloat(grown), w = from.x == 0.5 && from.y != 0.5 ? r.width : r.width * k, h = from.y == 0.5 ? (from.x == 0.5 ? r.height * min(1, k) : r.height) : r.height * k
            let box = CGRect(x: r.minX + (r.width - w) * from.x, y: r.minY + (r.height - h) * from.y, width: max(0, w), height: max(0, h))
            g.fill(Path(roundedRect: box, cornerRadius: min(corner, box.width / 2, box.height / 2), style: .continuous), with: .color(Color(color)))
        case .slice(let c, let r, let hole, let a, let b, let color):
            // One hand goes round and uncovers them all.
            let shown = Wet.pen(t / p.time), end = min(b, shown)
            guard end > a else { return }
            let R = r * CGFloat(0.86 + 0.14 * grown), gap = b - a > 0.995 ? 0 : 1.0
            func turn(_ x: Double, _ inset: Double, _ radius: CGFloat) -> Angle { .radians((x - 0.25) * 2 * .pi + inset * gap / Double(radius)) }
            guard (end - a) * 2 * .pi * Double(hole) > 2 * gap else {
                g.fill(Path { $0.move(to: c); $0.addArc(center: c, radius: R, startAngle: turn(a, 0, R), endAngle: turn(end, 0, R), clockwise: false); $0.closeSubpath() }.subtracting(circle(c, hole)), with: .color(Color(color)))
                return
            }
            g.fill(Path {
                $0.addArc(center: c, radius: R, startAngle: turn(a, 1, R), endAngle: turn(end, -1, R), clockwise: false)
                $0.addArc(center: c, radius: hole, startAngle: turn(end, -1, hole), endAngle: turn(a, 1, hole), clockwise: true)
                $0.closeSubpath()
            }, with: .color(Color(color)))
        case .disc(let c, let full, let color):
            // Stops short of the names above.
            let r = full * CGFloat(min(1.02, grown) / max(grown, 0.001))
            g.fill(circle(c, r * grown), with: .color(Color(color).opacity(night ? 0.3 : 0.2)))
            g.stroke(circle(c, r * grown), with: .color(Color(color)), lineWidth: 2)
        }
    }

    private func circle(_ c: CGPoint, _ r: CGFloat) -> Path { Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: max(0, r * 2), height: max(0, r * 2))) }
}

// MARK: Laying out

extension Plot {
    /// Picks places for values beside a line, where they touch neither it nor each other.
    private static func beside(_ points: [CGPoint], _ i: Int, _ room: CGSize, _ k: CGFloat, clear: [CGRect], line: [CGRect], in area: CGRect) -> CGPoint? {
        let p = points[i], y0 = i > 0 ? points[i - 1].y : nil, y1 = i < points.count - 1 ? points[i + 1].y : nil
        // Under the line only at the bottom of a dip.
        let dip = [y0, y1].compactMap { $0 }.allSatisfy { $0 < p.y - 1 }
        var best: (CGPoint, CGFloat)?
        for up in [CGFloat(-1), 1] {
            for far in [CGFloat(16), 20, 25] {
                for slide in stride(from: CGFloat(-0.9), through: 0.9, by: 0.15) {
                    let c = CGPoint(x: p.x + slide * room.width, y: p.y + up * far * k), box = CGRect(x: c.x - room.width / 2 - 2, y: c.y - room.height * 0.34, width: room.width + 4, height: room.height * 0.68)
                    let cost = abs(slide) * 10 + (far - 16) * 0.6 + ((up > 0) == dip ? 0 : 9)
                    if cost >= best?.1 ?? 1000 || !area.contains(box) { continue }
                    if clear.contains(where: { $0.intersects(box) }) || line.contains(where: { $0.intersects(box) }) { continue }
                    best = (c, cost)
                }
            }
        }
        return best?.0
    }

    /// Names along the bottom, every one or every second or third, always counted back from the last.
    private mutating func names(_ labels: [String], _ xs: [CGFloat], y: CGFloat, size: CGFloat) {
        let widest = labels.map { Self.room($0, size).width }.max() ?? 0, near = zip(xs, xs.dropFirst()).map { $1 - $0 }.min() ?? widest * 2
        let step = max(1, Int(((widest + 8) / max(1, near)).rounded(.up)))
        for i in labels.indices where (labels.count - 1 - i) % step == 0 {
            words.append(Word(text: labels[i], at: CGPoint(x: xs[i], y: y), side: 0.5, size: size, faint: true, delay: 0.1))
        }
    }

    /// Faint lines at round numbers, with the numbers down the left. Returns how much room those take.
    private mutating func ruled(_ ticks: [Double], like p: ChartPoint, from: CGFloat, to: CGFloat, size: CGFloat, y: (Double) -> CGFloat) {
        for v in ticks {
            add(.rule(CGPoint(x: from, y: y(v)), CGPoint(x: to, y: y(v)), 0.8), time: 0.4)
            words.append(Word(text: Ticks.text(v, like: p), at: CGPoint(x: from - 8, y: y(v)), side: 1, size: size, faint: true, delay: 0.05))
        }
    }

    static func bars(_ d: [ChartPoint], _ k: CGFloat) -> Plot {
        var p = Plot(), s = 13 * k
        let below = d.contains { $0.value < 0 }, years = d.allSatisfy { Double($0.label) != nil }
        var wide = d.map { room($0.text, s, true).width }.max() ?? 0
        let each = min(92 * k, max(34 * k, (380 * k) / CGFloat(d.count), min(wide + 9 * k, 640 * k / CGFloat(d.count)))), W = each * CGFloat(d.count)
        let split = years ? d.map { [$0.label] } : d.map { wrap($0.label, s, within: each - 8 * k) }
        // Long names need a line each, so the bars lie down.
        if !years, !below, d.count <= 12, split.contains(where: { l in l.count > 2 || l.contains { room($0, s).width > each - 4 * k } }) { return across(d, k) }
        if wide > each - 5 * k { s = max(10 * k, s * (each - 5 * k) / wide); wide = d.map { room($0.text, s, true).width }.max() ?? 0 }
        let thick = min(54 * k, each * 0.68), foot = BarPool.foot(thick), H = 190 * k, top = 26 * k
        let values = d.map(\.value), low = min(0, values.min()!), high = max(0, values.max()!), spread = max(high - low, .leastNonzeroMagnitude)
        func y(_ v: Double) -> CGFloat { top + H * CGFloat((high - v) / spread) }
        let xs = d.indices.map { each * (CGFloat($0) + 0.5) }, zero = y(0), under = below ? 22 * k : 0
        p.thick = thick
        p.pool = d.indices.map { CGPoint(x: xs[$0], y: y(values[$0]) + (values[$0] < 0 ? foot : 0)) } + [CGPoint(x: xs[0], y: zero)]
        // Every value sits the same way, on top of its bar. If they cannot all fit, only the ones that matter are written.
        let all = wide <= each - 3 * k, keep: Set<Int> = [values.firstIndex(of: values.max()!)!, values.firstIndex(of: values.min()!)!, d.count - 1]
        var used: [CGRect] = []
        for i in (all ? Array(d.indices) : [values.firstIndex(of: values.max()!)!] + keep.sorted(by: >)) {
            let down = values[i] < 0, tip = p.pool[i].y, base = zero + (down ? foot : 0)
            let w = Word(text: d[i].text, at: CGPoint(x: xs[i], y: tip + (down ? 13 : -13) * k), side: 0.5, size: s, bold: true,
                         delay: 0.12 + BarPool.gap * Double(i), ride: base - tip, from: BarPool.gap * Double(i))
            if !all, used.contains(where: { $0.insetBy(dx: -3, dy: 0).intersects(w.box) }) { continue }
            used.append(w.box)
            p.words.append(w)
        }
        let bottom = top + H + foot + under + 10 * k
        if years || split.allSatisfy({ $0.count == 1 }) { p.names(d.map(\.label), xs, y: bottom + 8 * k, size: 13 * k) } else {
            for (i, l) in split.enumerated() { p.write(l, CGPoint(x: xs[i], y: bottom), side: 0.5, size: 13 * k, faint: true, delay: 0.1) }
        }
        p.size = CGSize(width: W, height: bottom + 17 * k * CGFloat(split.map(\.count).max() ?? 1))
        return p
    }

    /// Bars that lie down, each with its name to the left and its value at the end.
    static func across(_ d: [ChartPoint], _ k: CGFloat) -> Plot {
        var p = Plot()
        let s = 14 * k, split = d.map { wrap($0.label, s, within: 170 * k) }, left = split.flatMap { $0 }.map { room($0, s).width }.max() ?? 0
        let long = 230 * k, most = max(d.map(\.value).max() ?? 1, .leastNonzeroMagnitude), x = left + 12 * k
        var y: CGFloat = 4 * k
        for (i, v) in d.enumerated() {
            let h = max(34 * k, s * 1.3 * CGFloat(split[i].count) + 10 * k), at = 0.06 * Double(i), w = max(3 * k, long * CGFloat(v.value / most))
            p.write(split[i], CGPoint(x: left, y: y + h / 2 - s * 0.65 * CGFloat(split[i].count)), side: 1, size: s, delay: at)
            p.add(.bar(CGRect(x: x, y: y + h / 2 - 10 * k, width: w, height: 20 * k), Palette.clay, 6 * k, from: .leading), at)
            p.words.append(Word(text: v.text, at: CGPoint(x: x + w + 9 * k, y: y + h / 2), side: 0, size: s, bold: true, delay: at + 0.25))
            y += h
        }
        p.size = CGSize(width: x + long + 9 * k + (d.map { room($0.text, s, true).width }.max() ?? 0), height: y)
        return p
    }

    static func lines(_ all: [Series], _ k: CGFloat) -> Plot {
        var p = Plot()
        let one = all.count == 1, first = all[0].points, n = first.count, s = 13 * k
        let values = all.flatMap(\.points).map(\.value), low = values.min()!, high = values.max()!, gap = high - low == 0 ? max(1, abs(high)) : high - low
        var ticks: [Double] = [], bottom = low - gap * 0.12, top = high
        if !one {
            bottom = low >= 0 && low < gap * 0.6 ? 0 : low - gap * 0.08
            // One line says nothing about the scale.
            ticks = (3...9).lazy.map { Ticks.round(bottom, high + gap * 0.05, about: $0) }.first { $0.count > 2 } ?? Ticks.round(bottom, high + gap * 0.05)
            top = max(high, ticks.last ?? high)
        }
        let widest = first.map { room($0.text, s, true).width }.max() ?? 0
        let left = one ? widest / 2 + 2 * k : (ticks.map { room(Ticks.text($0, like: first[0]), 12 * k).width }.max() ?? 0) + 8 + 6 * k
        let W = one ? min(660 * k, max(400 * k, CGFloat(n) * (widest + 10 * k))) : min(560 * k, max(360 * k, CGFloat(n) * 34 * k)), H = 180 * k, head = (one ? 32 : 12) * k
        func y(_ v: Double) -> CGFloat { head + H * CGFloat((top - v) / max(top - bottom, .leastNonzeroMagnitude)) }
        // Years are spaced by how far apart they are.
        let years = first.compactMap { Double($0.label) }, timed = years.count == n && zip(years, years.dropFirst()).allSatisfy(<)
        let xs: [CGFloat] = (0..<n).map { (i: Int) -> CGFloat in
            let along: Double = timed ? (years[i] - years[0]) / (years[n - 1] - years[0]) : Double(i) / Double(max(1, n - 1))
            return left + W * CGFloat(along)
        }
        let floor = head + H + (one ? 14 * k : 0)
        if one { p.add(.rule(CGPoint(x: 0, y: floor), CGPoint(x: left + W + widest / 2, y: floor), 1.2), time: 0.4) }
        else { p.ruled(ticks, like: first[0], from: left, to: left + W, size: 12 * k, y: y) }
        var ends: [(i: Int, y: CGFloat)] = []
        for (i, series) in all.enumerated() {
            let points = series.points.enumerated().map { CGPoint(x: xs[$0], y: y($1.value)) }, color = Self.color(i), at = Double(i) * 0.12
            p.add(.line(points, color, 3.2 * k, curved: false), at, time: 0.8)
            ends.append((i, points[n - 1].y))
            // When the pen reaches each point.
            var gone = [CGFloat(0)]
            for (a, b) in zip(points, points.dropFirst()) { gone.append(gone.last! + hypot(b.x - a.x, b.y - a.y)) }
            let whole = max(1, gone.last!), marks = (0...100).map { Double($0) / 100 }
            let passing: [Double] = gone.map { (g: CGFloat) -> Double in
                let share = Double(g / whole) - 0.001
                return (marks.first { Wet.pen($0) >= share } ?? 1) * 0.8 + at
            }
            guard one else { p.add(.dot(points[n - 1], 4.2 * k, color), passing[n - 1]); continue }
            for (c, when) in zip(points, passing) { p.add(.dot(c, (n > 24 ? 2.4 : 4.4) * k, color), when) }
            // The highest, the lowest and the last come first, so they are never the ones without room.
            let v = series.points.map(\.value), keep = [v.firstIndex(of: v.max()!)!, v.firstIndex(of: v.min()!)!, n - 1, 0]
            let trail = Layout.trail(points, width: 6 * k), area = CGRect(x: -20 * k, y: 0, width: left + W + widest + 20 * k, height: floor - 2)
            var used: [CGRect] = [], done: Set<Int> = []
            for j in keep + Array(0..<n) where done.insert(j).inserted {
                let r = room(series.points[j].text, s, true)
                guard let c = beside(points, j, r, k, clear: used, line: trail, in: area) else { continue }
                let x: CGFloat = c.x - r.width / 2 - 3, y: CGFloat = c.y - r.height * 0.4
                used.append(CGRect(x: x, y: y, width: r.width + 6, height: r.height * 0.8))
                p.words.append(Word(text: series.points[j].text, at: c, side: 0.5, size: s, bold: true, delay: passing[j] + 0.05))
            }
        }
        var right = left + W + widest / 2
        if !one {
            // Each line is named at its end. Names that would touch are moved apart, with a dot to tell whose they are.
            ends.sort { $0.y < $1.y }
            for i in ends.indices.dropFirst() { ends[i].y = max(ends[i].y, ends[i - 1].y + 19 * k) }
            let over = max(0, (ends.last?.y ?? 0) - (head + H))
            for i in ends.indices { ends[i].y -= over }
            for (i, y) in ends {
                let x = left + W + 16 * k, last = all[i].points[n - 1].text, name = room(all[i].name, s, true).width
                p.add(.dot(CGPoint(x: x + 4 * k, y: y), 4 * k, Self.color(i)), 0.75)
                p.words.append(Word(text: all[i].name, at: CGPoint(x: x + 13 * k, y: y), side: 0, size: s, bold: true, delay: 0.8))
                p.words.append(Word(text: last, at: CGPoint(x: x + 19 * k + name, y: y), side: 0, size: s, faint: true, delay: 0.8))
                right = max(right, x + 19 * k + name + room(last, s).width)
            }
        }
        p.names(first.map(\.label), xs, y: floor + 16 * k, size: s)
        p.size = CGSize(width: right, height: floor + 26 * k)
        return p
    }

    /// What each colour stands for, in a row along the top. Returns its height.
    private mutating func key(_ names: [String], within width: CGFloat, _ k: CGFloat) -> CGFloat {
        var x: CGFloat = 0, y = 9 * k
        for (i, n) in names.enumerated() {
            let w = Self.room(n, 13 * k).width + 30 * k
            if x > 0, x + w > width { x = 0; y += 20 * k }
            add(.dot(CGPoint(x: x + 5 * k, y: y), 5 * k, Self.color(i)), 0.05 * Double(i))
            words.append(Word(text: n, at: CGPoint(x: x + 15 * k, y: y), side: 0, size: 13 * k, delay: 0.05 * Double(i)))
            x += w
        }
        return y + 14 * k
    }

    static func groups(_ all: [Series], _ k: CGFloat) -> Plot {
        var p = Plot()
        let steps = all[0].points.map(\.label), n = steps.count, m = all.count, s = 12 * k
        let widest = all.flatMap(\.points).map { room($0.text, s, true).width }.max() ?? 0
        // Values stand on the bars if there is room for all of them. Otherwise there are lines to read them by.
        let roomy = CGFloat(n * m) * (widest + 5 * k) + CGFloat(n) * 16 * k <= 620 * k, bar = roomy ? max(22 * k, widest + 5 * k) : max(5 * k, min(20 * k, 500 * k / CGFloat(n * m)))
        let each = bar * CGFloat(m) + max(14 * k, bar * 0.7)
        let values = all.flatMap(\.points).map(\.value), high = max(0, values.max()!), low = min(0, values.min()!)
        let ticks = roomy ? [] : Ticks.round(low, high * 1.05), top = max(high, ticks.last ?? high), spread = max(top - low, .leastNonzeroMagnitude)
        let left = roomy ? 0 : (ticks.map { room(Ticks.text($0, like: all[0].points[0]), s).width }.max() ?? 0) + 12 * k, W = each * CGFloat(n)
        let head = p.key(all.map(\.name), within: left + W, k) + (roomy ? 20 : 8) * k, H = 170 * k
        func y(_ v: Double) -> CGFloat { head + H * CGFloat((top - v) / spread) }
        if !roomy { p.ruled(ticks, like: all[0].points[0], from: left, to: left + W, size: s, y: y) }
        p.add(.rule(CGPoint(x: left, y: y(0)), CGPoint(x: left + W, y: y(0)), 1.2), time: 0.4)
        for i in 0..<n {
            for j in 0..<m {
                let v = all[j].points[i], x = left + each * (CGFloat(i) + 0.5) + bar * (CGFloat(j) - CGFloat(m) / 2), at = 0.05 * Double(i) + 0.04 * Double(j), a = y(max(0, v.value)), b = y(min(0, v.value))
                p.add(.bar(CGRect(x: x + 1, y: a, width: bar - 2, height: max(1, b - a)), Self.color(j), 5 * k, from: v.value < 0 ? .top : .bottom), at)
                if roomy { p.words.append(Word(text: v.text, at: CGPoint(x: x + bar / 2, y: v.value < 0 ? b + 10 * k : a - 10 * k), side: 0.5, size: s, bold: true, delay: at + 0.2)) }
            }
        }
        let xs = (0..<n).map { left + each * (CGFloat($0) + 0.5) }, foot = head + H + (low < 0 && roomy ? 20 : 0) * k + 8 * k
        let split = steps.map { wrap($0, 13 * k, within: each - 6 * k) }, fits = n <= 12 && split.allSatisfy { $0.count <= 2 && $0.allSatisfy { room($0, 13 * k).width <= each } }
        if fits { for i in 0..<n { p.write(split[i], CGPoint(x: xs[i], y: foot), side: 0.5, size: 13 * k, faint: true, delay: 0.1) } } else { p.names(steps, xs, y: foot + 9 * k, size: 13 * k) }
        p.size = CGSize(width: left + W, height: foot + 17 * k * CGFloat(fits ? split.map(\.count).max()! : 1) + 2 * k)
        return p
    }

    static func pie(_ given: [ChartPoint], _ k: CGFloat) -> Plot {
        var p = Plot(), d = given.sorted { $0.value > $1.value }
        let total = d.reduce(0) { $0 + $1.value }
        if d.count > 6 {
            // What was already called other goes in with the rest.
            if let i = d.firstIndex(where: { ["other", "others"].contains($0.label.lowercased()) }) { d.append(d.remove(at: i)) }
            let rest = d[5...].reduce(0) { $0 + $1.value }
            d = Array(d.prefix(5)) + [ChartPoint(label: "Other", value: rest, text: Ticks.text(rest, like: d[0]))]
        }
        let percent = { (v: Double) -> String in let x = v / total * 100; return x > 0 && x < 1 ? "<1%" : String(format: "%.0f%%", x) }
        // Figures that are already shares are not written twice.
        let shares = abs(total - 100) < 2.5 && d.allSatisfy { $0.unit.before.isEmpty && ["", "%"].contains($0.unit.after) }
        let r = 88 * k, s = 14 * k, row = 27 * k, H = max(r * 2, row * CGFloat(d.count)), c = CGPoint(x: r, y: H / 2)
        var at = 0.0
        let x = r * 2 + 30 * k, names = d.map { wrap($0.label, s, within: 190 * k).count > 1 ? String($0.label.prefix(26)) : $0.label }, wide = names.map { room($0, s).width }.max() ?? 0
        var right = x
        for (i, v) in d.enumerated() {
            let part = v.value / total, other = v.label == "Other" && i == d.count - 1 && given.count > 6, color = other ? Palette.quiet : Self.color(i)
            p.add(.slice(c, r, r * 0.56, at, at + part, color), time: 0.9)
            let y = H / 2 + (CGFloat(i) - CGFloat(d.count - 1) / 2) * row, when = 0.1 + 0.7 * at
            p.add(.dot(CGPoint(x: x + 5 * k, y: y), 5 * k, color), when)
            p.words.append(Word(text: names[i], at: CGPoint(x: x + 18 * k, y: y), side: 0, size: s, delay: when))
            let share = shares ? (v.text.contains("%") ? v.text : v.text + "%") : percent(v.value), end = x + 18 * k + wide + 16 * k + 42 * k
            p.words.append(Word(text: share, at: CGPoint(x: end, y: y), side: 1, size: s, bold: true, delay: when))
            right = max(right, end)
            if !shares, !v.text.contains("%") {
                let w = d.map { room($0.text, s).width }.max() ?? 0
                p.words.append(Word(text: v.text, at: CGPoint(x: end + 14 * k + w, y: y), side: 1, size: s, faint: true, delay: when))
                right = max(right, end + 14 * k + w)
            }
            at += part
        }
        p.words.append(Word(text: shares ? (d[0].text.contains("%") ? d[0].text : d[0].text + "%") : percent(d[0].value), at: c, side: 0.5, size: 24 * k, bold: true, delay: 0.35))
        p.size = CGSize(width: right, height: H)
        return p
    }

    static func scatter(_ across: String, _ upward: String, _ d: [Spot], _ k: CGFloat) -> Plot {
        var p = Plot()
        func span(_ v: [Double]) -> (Double, Double) { let a = v.min()!, b = v.max()!, g = b - a == 0 ? max(1, abs(b)) : b - a; return (a >= 0 && a < g * 0.4 ? 0 : a - g * 0.1, b + g * 0.08) }
        let (x0, x1) = span(d.map(\.x.value)), (y0, y1) = span(d.map(\.y.value)), s = 12 * k
        let ys = Ticks.round(y0, y1), xs = Ticks.round(x0, x1, about: 5), left = (ys.map { room(Ticks.text($0, like: d[0].y), s).width }.max() ?? 0) + 14 * k, W = 400 * k, H = 220 * k, head = 26 * k
        func at(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: left + W * CGFloat((x - x0) / (x1 - x0)), y: head + H * CGFloat((y1 - y) / (y1 - y0))) }
        p.words.append(Word(text: upward, at: CGPoint(x: 0, y: 7 * k), side: 0, size: s, bold: true))
        p.ruled(ys, like: d[0].y, from: left, to: left + W, size: s) { at(x0, $0).y }
        for v in xs { p.words.append(Word(text: Ticks.text(v, like: d[0].x), at: CGPoint(x: at(v, y0).x, y: head + H + 13 * k), side: 0.5, size: s, faint: true, delay: 0.05)) }
        p.words.append(Word(text: across, at: CGPoint(x: left + W, y: head + H + 32 * k), side: 1, size: s, bold: true))
        let spots = d.map { at($0.x.value, $0.y.value) }
        var used = spots.map { CGRect(x: $0.x - 6 * k, y: $0.y - 6 * k, width: 12 * k, height: 12 * k) }
        for (i, c) in spots.enumerated() {
            let when = 0.2 + 0.5 * Double((c.x - left) / W), r = room(d[i].name, 13 * k)
            p.add(.dot(c, 5 * k, Palette.clay), when)
            let tries: [(CGPoint, CGFloat)] = [(CGPoint(x: c.x + 10 * k, y: c.y), 0), (CGPoint(x: c.x - 10 * k, y: c.y), 1), (CGPoint(x: c.x, y: c.y - 15 * k), 0.5), (CGPoint(x: c.x, y: c.y + 15 * k), 0.5)]
            for (a, side) in tries {
                let box = CGRect(x: a.x - r.width * side, y: a.y - r.height * 0.4, width: r.width, height: r.height * 0.8)
                guard box.minX > left - 4, box.maxX < left + W + 30 * k, box.maxY < head + H, !used.contains(where: { $0.intersects(box) }) else { continue }
                used.append(box)
                p.words.append(Word(text: d[i].name, at: a, side: side, size: 13 * k, delay: when + 0.1))
                break
            }
        }
        p.size = CGSize(width: left + W + 30 * k, height: head + H + 40 * k)
        return p
    }

    static func timeline(_ d: [Topic], _ k: CGFloat) -> Plot {
        var p = Plot()
        let s = 14 * k
        if d.count <= 5 {
            let each = 128 * k, W = each * CGFloat(d.count), y = 38 * k
            let names = d.map { wrap($0.name, s, true, within: each - 12 * k).joined(separator: " ") }
            p.add(.line([CGPoint(x: each / 2 - 30 * k, y: y), CGPoint(x: W - each / 2 + 30 * k, y: y)], Palette.quiet, 2.4 * k, curved: false), time: 0.9)
            var low = y
            for (i, t) in d.enumerated() {
                let x = each * (CGFloat(i) + 0.5), at = 0.15 + 0.6 * Double(i) / Double(d.count)
                p.add(.dot(CGPoint(x: x, y: y), 7 * k, Palette.clay), at)
                p.words.append(Word(text: names[i], at: CGPoint(x: x, y: y - 24 * k), side: 0.5, size: s, bold: true, delay: at + 0.05))
                low = max(low, p.write(wrap(t.points.joined(separator: ", "), 13 * k, within: each - 14 * k), CGPoint(x: x, y: y + 16 * k), side: 0.5, size: 13 * k, delay: at + 0.1))
            }
            p.size = CGSize(width: W, height: low)
        } else {
            let left = d.map { room($0.name, s, true).width }.max() ?? 0, x = left + 20 * k
            var y: CGFloat = 0, dots: [CGFloat] = [], wide: CGFloat = 0
            for (i, t) in d.enumerated() {
                let lines = wrap(t.points.joined(separator: ", "), s, within: 280 * k), at = 0.1 + 0.07 * Double(i)
                dots.append(y + s * 0.65)
                p.words.append(Word(text: t.name, at: CGPoint(x: left, y: y + s * 0.65), side: 1, size: s, bold: true, delay: at))
                wide = max(wide, lines.map { room($0, s).width }.max() ?? 0)
                y = p.write(lines, CGPoint(x: x + 20 * k, y: y), side: 0, size: s, delay: at + 0.05) + 13 * k
            }
            p.add(.line([CGPoint(x: x, y: dots[0]), CGPoint(x: x, y: dots.last!)], Palette.quiet, 2.4 * k, curved: false), time: 0.9)
            for (i, y) in dots.enumerated() { p.add(.dot(CGPoint(x: x, y: y), 6 * k, Palette.clay), 0.1 + 0.07 * Double(i)) }
            p.size = CGSize(width: x + 20 * k + wide, height: y - 13 * k)
        }
        return p
    }

    static func meter(_ d: [ChartPoint], _ k: CGFloat) -> Plot {
        var p = Plot()
        let s = 15 * k, W = max(300 * k, d.map { room($0.label, s).width + room($0.text, s, true).width + 24 * k }.max() ?? 0), row = 50 * k
        for (i, v) in d.enumerated() {
            let y = row * CGFloat(i), at = 0.08 * Double(i)
            p.words.append(Word(text: v.label, at: CGPoint(x: 0, y: y + 10 * k), side: 0, size: s, delay: at))
            p.words.append(Word(text: v.text, at: CGPoint(x: W, y: y + 10 * k), side: 1, size: s, bold: true, delay: at + 0.2))
            let track = CGRect(x: 0, y: y + 24 * k, width: W, height: 11 * k)
            p.add(.bar(track, Palette.quiet.mixed(Palette.ivory, 0.72), 6 * k, from: .leading), at, time: 0)
            if v.value > 0 { p.add(.bar(CGRect(x: 0, y: track.minY, width: max(track.height, W * CGFloat(v.value)), height: track.height), Palette.clay, 6 * k, from: .leading), at + 0.1) }
        }
        p.size = CGSize(width: W, height: row * CGFloat(d.count) - 13 * k)
        return p
    }

    static func versus(_ d: [Topic], _ k: CGFloat) -> Plot {
        var p = Plot()
        let s = 14 * k, each = (d.count > 2 ? 168 : 200) * k, gap = 36 * k
        var low: CGFloat = 0
        for (i, t) in d.enumerated() {
            let x = (each + gap) * CGFloat(i), at = 0.1 * Double(i)
            p.add(.bar(CGRect(x: x, y: 0, width: 26 * k, height: 5 * k), Self.color(i), 3 * k, from: .leading), at)
            var y = p.write(wrap(t.name, 17 * k, true, within: each), CGPoint(x: x, y: 13 * k), side: 0, size: 17 * k, bold: true, delay: at) + 8 * k
            for (j, point) in t.points.enumerated() {
                let when = at + 0.12 + 0.05 * Double(j)
                p.add(.dot(CGPoint(x: x + 3 * k, y: y + s * 0.65), 2.6 * k, Self.color(i)), when)
                y = p.write(wrap(point, s, within: each - 14 * k), CGPoint(x: x + 14 * k, y: y), side: 0, size: s, delay: when) + 7 * k
            }
            low = max(low, y)
        }
        for i in 1..<d.count { let x = (each + gap) * CGFloat(i) - gap / 2; p.add(.rule(CGPoint(x: x, y: 2 * k), CGPoint(x: x, y: low - 7 * k), 0.8), time: 0.5) }
        p.size = CGSize(width: (each + gap) * CGFloat(d.count) - gap, height: low - 7 * k)
        return p
    }

    static func venn(_ a: Topic, _ b: Topic, _ both: [String], _ k: CGFloat) -> Plot {
        var p = Plot()
        let r = 122 * k, apart = 156 * k, s = 13 * k, top = 30 * k, c1 = CGPoint(x: r, y: top + r), c2 = CGPoint(x: r + apart, y: top + r)
        p.add(.disc(c1, r, Self.color(0)))
        p.add(.disc(c2, r, Self.color(1)), 0.12)
        func block(_ points: [String], _ x: CGFloat, _ width: CGFloat, _ at: Double) {
            let rows = points.map { wrap($0, s, within: width) }, h = rows.reduce(0) { $0 + CGFloat($1.count) * s * 1.3 } + CGFloat(max(0, rows.count - 1)) * 6 * k
            var y = c1.y - h / 2
            for (i, l) in rows.enumerated() { y = p.write(l, CGPoint(x: x, y: y), side: 0.5, size: s, delay: at + 0.05 * Double(i)) + 6 * k }
        }
        p.words.append(Word(text: a.name, at: CGPoint(x: c1.x - 20 * k, y: 12 * k), side: 0.5, size: 16 * k, bold: true, delay: 0.2))
        p.words.append(Word(text: b.name, at: CGPoint(x: c2.x + 20 * k, y: 12 * k), side: 0.5, size: 16 * k, bold: true, delay: 0.3))
        block(a.points, (apart - r + r - r + r) / 2 + 2 * k, 118 * k, 0.35)
        block(b.points, c2.x + r - (apart / 2) - 2 * k, 118 * k, 0.45)
        block(both, (c1.x + c2.x) / 2, 78 * k, 0.6)
        p.size = CGSize(width: r * 2 + apart, height: top + r * 2)
        return p
    }

    static func mind(_ middle: String, _ d: [Topic], _ k: CGFloat) -> Plot {
        var p = Plot()
        let s = 15 * k, side = 158 * k, title = wrap(middle, 17 * k, true, within: 150 * k), half = CGSize(width: (title.map { room($0, 17 * k, true).width }.max() ?? 0) / 2 + 20 * k, height: 22 * k * CGFloat(title.count) / 2 + 13 * k)
        typealias Row = (topic: Topic, name: [String], under: [String], height: CGFloat, i: Int)
        let rows: [Row] = d.enumerated().map { i, t in
            let n = wrap(t.name, s, true, within: side), u = t.points.isEmpty ? [] : wrap(t.points.joined(separator: ", "), 13 * k, within: side)
            return (t, n, u, CGFloat(n.count) * s * 1.3 + CGFloat(u.count) * 13 * k * 1.3 + 20 * k, i)
        }
        let cut = (d.count + 1) / 2, sides = [Array(rows.prefix(cut)), Array(rows.dropFirst(cut))]
        let H = max(half.height * 2, sides.map { $0.reduce(0) { $0 + $1.height } }.max() ?? 0), reach = 62 * k
        // Only as wide as the words on each side.
        let wide = sides.map { $0.flatMap { r in r.name.map { room($0, s, true).width } + r.under.map { room($0, 13 * k).width } }.max() ?? 0 }
        let c = CGPoint(x: (sides[1].isEmpty ? 0 : wide[1] + 10 * k + reach) + half.width, y: H / 2)
        for (n, column) in sides.enumerated() where !column.isEmpty {
            let way: CGFloat = n == 0 ? 1 : -1, x = c.x + way * (half.width + reach)
            var y = (H - column.reduce(0) { $0 + $1.height }) / 2
            for r in column {
                let at = 0.15 + 0.06 * Double(r.i), mid = y + r.height / 2, from = c.x + way * (half.width - 8 * k)
                // A smooth bend out of the middle.
                let to: CGFloat = x - way * 4 * k
                let bend: [CGPoint] = (0...16).map { (j: Int) -> CGPoint in
                    let u = CGFloat(j) / 16, rise = CGFloat(Wet.pen(Double(u)))
                    return CGPoint(x: from + (to - from) * u, y: c.y + (mid - c.y) * rise)
                }
                p.add(.line(bend, Self.color(r.i % 5), 3 * k, curved: true), at, time: 0.4)
                let low = p.write(r.name, CGPoint(x: x + way * 6 * k, y: y + 10 * k), side: n == 0 ? 0 : 1, size: s, bold: true, delay: at + 0.25)
                p.write(r.under, CGPoint(x: x + way * 6 * k, y: low), side: n == 0 ? 0 : 1, size: 13 * k, faint: true, delay: at + 0.3)
                y += r.height
            }
        }
        p.add(.bar(CGRect(x: c.x - half.width, y: c.y - half.height, width: half.width * 2, height: half.height * 2), Palette.clay, half.height, from: .center))
        for (i, l) in title.enumerated() {
            p.words.append(Word(text: l, at: CGPoint(x: c.x, y: c.y + (CGFloat(i) - CGFloat(title.count - 1) / 2) * 22 * k), side: 0.5, size: 17 * k, bold: true, on: Palette.ivory, delay: 0.12))
        }
        p.size = CGSize(width: c.x + half.width + reach + 6 * k + wide[0], height: H)
        return p
    }

    static func funnel(_ d: [ChartPoint], _ k: CGFloat) -> Plot {
        var p = Plot()
        let s = 14 * k, row = 42 * k, wide = 230 * k, left = d.map { room($0.label, s).width }.max()! + 18 * k, most = d.map(\.value).max()!, first = d[0].value
        var right: CGFloat = 0
        for (i, v) in d.enumerated() {
            let y = row * CGFloat(i), w = max(6 * k, wide * CGFloat(v.value / most)), at = 0.1 * Double(i), x = left + wide + 18 * k
            p.words.append(Word(text: v.label, at: CGPoint(x: left - 18 * k, y: y + row / 2), side: 1, size: s, delay: at))
            p.add(.bar(CGRect(x: left + (wide - w) / 2, y: y + 3 * k, width: w, height: row - 6 * k), Palette.clay.mixed(Palette.ivory, 0.09 * Double(i)), 9 * k, from: .center), at)
            p.words.append(Word(text: v.text, at: CGPoint(x: x, y: y + row / 2), side: 0, size: s, bold: true, delay: at + 0.2))
            let mine = d.map { room($0.text, s, true).width }.max()!
            right = max(right, x + mine)
            if i > 0, first > 0 {
                let share = String(format: v.value / first < 0.01 && v.value > 0 ? "<1%%" : "%.0f%%", v.value / first * 100)
                p.words.append(Word(text: share, at: CGPoint(x: x + mine + 12 * k, y: y + row / 2), side: 0, size: s, faint: true, delay: at + 0.25))
                right = max(right, x + mine + 12 * k + room(share, s).width)
            }
        }
        p.size = CGSize(width: right, height: row * CGFloat(d.count))
        return p
    }

    static func table(_ rows: [[String]], _ k: CGFloat) -> Plot {
        var p = Plot()
        let s = 14 * k, n = rows[0].count, most = (n > 4 ? 118 : n > 2 ? 160 : 230) * k, gap = 26 * k
        let split = rows.enumerated().map { r, row in row.map { wrap($0, s, r == 0, within: most) } }
        let widths = (0..<n).map { c in split.enumerated().flatMap { r, row in row[c].map { room($0, s, r == 0).width } }.max() ?? 0 }
        // Figures line up on the right.
        let figures = (0..<n).map { c in c > 0 && rows.dropFirst().allSatisfy { $0[c].isEmpty || $0[c].contains(where: \.isNumber) && $0[c].filter(\.isLetter).count < 3 } }
        let W = widths.reduce(0, +) + gap * CGFloat(n - 1)
        var y: CGFloat = 0
        for (r, row) in split.enumerated() {
            let h = CGFloat(row.map(\.count).max()!) * s * 1.3, at = 0.05 * Double(r)
            var x: CGFloat = 0
            for c in 0..<n {
                p.write(row[c], CGPoint(x: x + (figures[c] ? widths[c] : 0), y: y), side: figures[c] ? 1 : 0, size: s, bold: r == 0, delay: at)
                x += widths[c] + gap
            }
            y += h + 8 * k
            if r < split.count - 1 { p.add(.rule(CGPoint(x: 0, y: y), CGPoint(x: W, y: y), r == 0 ? 1.4 : 0.7), at, time: 0.45); y += 8 * k }
        }
        p.size = CGSize(width: W, height: y - 8 * k)
        return p
    }

    static func of(_ f: Figure, _ k: CGFloat) -> Plot {
        var p: Plot
        switch f {
        case .pie(let d): p = pie(d, k)
        case .lines(let s): p = lines(s, k)
        case .groups(let s): p = groups(s, k)
        case .scatter(let x, let y, let d): p = scatter(x, y, d, k)
        case .timeline(let d): p = timeline(d, k)
        case .meter(let d): p = meter(d, k)
        case .versus(let d): p = versus(d, k)
        case .venn(let a, let b, let both): p = venn(a, b, both, k)
        case .mind(let c, let d): p = mind(c, d, k)
        case .funnel(let d): p = funnel(d, k)
        case .table(let r): p = table(r, k)
        }
        p.finish()
        return p
    }
}
