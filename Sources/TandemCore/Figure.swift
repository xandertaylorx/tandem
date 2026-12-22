import Foundation

/// A named row of figures on a chart that compares several.
public struct Series: Equatable, Sendable {
    public let name: String, points: [ChartPoint]
    public init(name: String, points: [ChartPoint]) { self.name = name; self.points = points }
}

/// A heading with what belongs under it.
public struct Topic: Equatable, Sendable {
    public let name: String, points: [String]
    public init(name: String, points: [String] = []) { self.name = name; self.points = points }
}

public struct Spot: Equatable, Sendable {
    public let name: String, x: ChartPoint, y: ChartPoint
    public init(name: String, x: ChartPoint, y: ChartPoint) { self.name = name; self.x = x; self.y = y }
}

/// Charts and figures that are worked out and laid out by the app. The model only gives the words and the numbers.
public enum Figure: Equatable, Sendable {
    case pie([ChartPoint])
    /// Several lines, or groups of bars, over the same steps.
    case lines([Series])
    case groups([Series])
    case scatter(String, String, [Spot])
    case timeline([Topic])
    /// How full things are, from 0 to 1.
    case meter([ChartPoint])
    case versus([Topic])
    case venn(Topic, Topic, [String])
    case mind(String, [Topic])
    case funnel([ChartPoint])
    /// The first row is the headings.
    case table([[String]])

    static let verbs: Set<String> = ["pie", "donut", "lines", "groups", "scatter", "timeline", "meter", "versus", "venn", "mind", "funnel", "table"]

    static func parse(_ verb: String, _ rest: String) -> Figure? {
        let parts = rest.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !parts.isEmpty else { return nil }
        switch verb {
        case "pie", "donut":
            let p = parts.compactMap { ChartPoint(parsing: $0) }.filter { $0.value > 0 }
            return p.count < 2 ? nil : .pie(Array(p.prefix(24)))
        case "funnel":
            let p = parts.compactMap { ChartPoint(parsing: $0) }.filter { $0.value >= 0 }
            return p.count < 2 || p.allSatisfy { $0.value == 0 } ? nil : .funnel(Array(p.prefix(8)))
        case "meter":
            let p = parts.compactMap(share)
            return p.isEmpty ? nil : .meter(Array(p.prefix(8)))
        case "lines", "groups":
            let steps = list(parts[0])
            let rows = parts.dropFirst().compactMap { row -> Series? in
                // “United Kingdom 1.5, 1.4” or “United Kingdom: 1.5, 1.4”
                var cells = list(row)
                guard let first = cells.first, let start = ChartPoint(parsing: first) else { return nil }
                cells[0] = start.text
                let values = zip(steps, cells).compactMap { ChartPoint(parsing: "\($0) \($1)", label: $0) }
                return values.count == cells.count && values.count == steps.count ? Series(name: start.label, points: values) : nil
            }
            guard steps.count > 1, steps.count <= 60, !rows.isEmpty, rows.count == parts.count - 1 else { return nil }
            return verb == "lines" ? .lines(Array(rows.prefix(5))) : .groups(Array(rows.prefix(5)))
        case "scatter":
            let axes = list(parts[0])
            let spots = parts.dropFirst().compactMap { row -> Spot? in
                let cells = list(row)
                guard cells.count == 2, let x = ChartPoint(parsing: cells[0]), let y = ChartPoint(parsing: "y \(cells[1])") else { return nil }
                return Spot(name: x.label, x: x, y: y)
            }
            return axes.count == 2 && spots.count > 1 ? .scatter(axes[0], axes[1], Array(spots.prefix(60))) : nil
        case "timeline":
            let t = parts.compactMap { p -> Topic? in
                // A colon after the date when it has more than one word: “March 2020: Lockdown”
                if let c = p.range(of: ": ") { return Topic(name: String(p[..<c.lowerBound]), points: [String(p[c.upperBound...])]) }
                let w = p.split(separator: " ", maxSplits: 1).map(String.init)
                return w.count == 2 ? Topic(name: w[0], points: [w[1]]) : nil
            }
            return t.count < 2 ? nil : .timeline(Array(t.prefix(10)))
        case "versus":
            let t = parts.map(topic)
            return t.count < 2 ? nil : .versus(t.prefix(4).map { Topic(name: $0.name, points: Array($0.points.prefix(6))) })
        case "venn":
            guard parts.count >= 2 else { return nil }
            let t = parts.map(topic)
            return .venn(cut(t[0]), cut(t[1]), t.count > 2 ? Array((t[2].points.isEmpty ? [t[2].name] : t[2].points).prefix(4)) : [])
        case "mind":
            return parts.count < 3 ? nil : .mind(parts[0], parts.dropFirst().prefix(8).map { let t = topic($0); return Topic(name: t.name, points: Array(t.points.prefix(4))) })
        case "table":
            let rows = parts.map(list), across = min(6, rows.map(\.count).max() ?? 0)
            return rows.count < 2 || across < 2 ? nil : .table(rows.prefix(11).map { r in (0..<across).map { $0 < r.count ? r[$0] : "" } })
        default: return nil
        }
    }

    private static func cut(_ t: Topic) -> Topic { Topic(name: t.name, points: Array(t.points.prefix(4))) }

    /// Commas with a space after them separate things, so “1,200, 900” is two figures.
    static func list(_ s: String) -> [String] {
        s.components(separatedBy: s.contains(", ") ? ", " : ",").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func topic(_ s: String) -> Topic {
        guard let c = s.firstIndex(of: ":") else { return Topic(name: s) }
        // A comma inside a figure, as in £2,500, does not separate anything.
        let points = s[s.index(after: c)...].replacingOccurrences(of: #",(?!\d{3}(?!\d))\s*"#, with: "\n", options: .regularExpression)
        return Topic(name: s[..<c].trimmingCharacters(in: .whitespaces), points: points.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
    }

    /// “Storage 72%” or “Goals 3/5”, as a share of the whole.
    private static func share(_ s: String) -> ChartPoint? {
        let words = s.split(separator: " ")
        if let last = words.last, words.count > 1, case let f = last.split(separator: "/").compactMap({ Double($0) }), f.count == 2, f[1] > 0 {
            return ChartPoint(label: words.dropLast().joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: ": ")), value: min(1, max(0, f[0] / f[1])), text: String(last))
        }
        guard let p = ChartPoint(parsing: s) else { return nil }
        return ChartPoint(label: p.label, value: min(1, max(0, p.value / 100)), text: p.text.contains("%") ? p.text : p.text + "%")
    }

    /// The line that draws it, so the model can be told what is on show.
    public var line: String {
        func figures(_ p: [ChartPoint]) -> String { p.map { "\($0.label) \($0.text)" }.joined(separator: " | ") }
        func topics(_ t: [Topic], _ mark: String = ": ") -> String { t.map { $0.points.isEmpty ? $0.name : $0.name + mark + $0.points.joined(separator: ", ") }.joined(separator: " | ") }
        func series(_ s: [Series]) -> String {
            ([s.first?.points.map(\.label).joined(separator: ", ") ?? ""] + s.map { "\($0.name) " + $0.points.map(\.text).joined(separator: ", ") }).joined(separator: " | ")
        }
        switch self {
        case .pie(let p): return "pie " + figures(p)
        case .lines(let s): return "lines " + series(s)
        case .groups(let s): return "groups " + series(s)
        case .scatter(let x, let y, let d): return "scatter \(x), \(y) | " + d.map { "\($0.name) \($0.x.text), \($0.y.text)" }.joined(separator: " | ")
        case .timeline(let t): return "timeline " + topics(t)
        case .meter(let p): return "meter " + figures(p)
        case .versus(let t): return "versus " + topics(t)
        case .venn(let a, let b, let both): return "venn " + topics([a, b] + (both.isEmpty ? [] : [Topic(name: "Both", points: both)]))
        case .mind(let c, let t): return "mind \(c) | " + topics(t)
        case .funnel(let p): return "funnel " + figures(p)
        case .table(let r): return "table " + r.map { $0.joined(separator: ", ") }.joined(separator: " | ")
        }
    }
}

extension ChartPoint {
    /// “2007 £2.00”, “2007: 2.00” or “Rent 1.2k”: a name, then its value.
    init?(parsing s: String, label given: String? = nil) {
        let words = s.split(separator: " ").map(String.init)
        guard words.count > 1, let text = words.last else { return nil }
        let bare = text.lowercased().filter { !"£$€¥%~,+".contains($0) }
        let sizes: [(String, Double)] = [("bn", 1e9), ("tn", 1e12), ("k", 1e3), ("m", 1e6), ("b", 1e9), ("t", 1e12)]
        let size = sizes.first { bare.hasSuffix($0.0) }
        guard let n = Double(String(bare.dropLast(size?.0.count ?? 0))), n.isFinite else { return nil }
        let label = given ?? words.dropLast().joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: ":\"“” "))
        guard !label.isEmpty else { return nil }
        self.init(label: label, value: n * (size?.1 ?? 1), text: text)
    }

    /// What goes round the number, such as £ and k, and how much one of it is worth. Values on an axis are written the same way.
    public var unit: (before: String, after: String, worth: Double) {
        let before = text.prefix { !$0.isNumber && !"-+.".contains($0) }, after = String(text.reversed().prefix { !$0.isNumber }.reversed())
        let n = Double(text.dropFirst(before.count).dropLast(after.count).filter { $0 != "," && $0 != "+" }) ?? 0
        return (String(before), after, n == 0 || value == 0 ? 1 : value / n)
    }
}

/// Round numbers for the lines behind a chart.
public enum Ticks {
    public static func round(_ low: Double, _ high: Double, about n: Int = 3) -> [Double] {
        guard high > low, (high - low).isFinite else { return [low] }
        let rough = (high - low) / Double(n), size = pow(10, floor(log10(rough)))
        let step = [1, 2, 2.5, 5, 10].map { $0 * size }.first { $0 >= rough * 0.99 } ?? 10 * size
        return stride(from: (low / step).rounded(.up), through: (high / step + 1e-9).rounded(.down), by: 1).map { $0 * step }
    }
    public static func text(_ v: Double, like p: ChartPoint) -> String {
        let u = p.unit, n = v / u.worth, s = abs(n - n.rounded()) < 1e-6 ? String(format: "%.0f", n) : String(format: abs(n * 10 - (n * 10).rounded()) < 1e-6 ? "%.1f" : "%.2f", n)
        return s.hasPrefix("-") ? "-" + u.before + s.dropFirst() + u.after : u.before + s + u.after
    }
}
