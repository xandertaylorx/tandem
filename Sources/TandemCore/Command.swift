import CoreGraphics
import Foundation

/// Something a command can point at: an element from the screen map, or raw coordinates.
public enum Target: Equatable, Sendable {
    case element(Int)
    case point(CGPoint)
    case rect(CGRect)
}

public enum ClickKind: String, Equatable, Sendable { case single, double, right, shift, command }
public enum ScrollDirection: String, Equatable, Sendable { case up, down, left, right, top, bottom }
public enum MarkKind: String, Equatable, Sendable, CaseIterable {
    case circle, box, arrow, underline, highlight, note, write
    /// A name badge that rides above a person or control.
    case tag
    /// Solid shapes with words inside, for diagrams.
    case oval, rect
    /// True for drawings that point at something on the screen, as opposed to standing on their own.
    public var points: Bool { ![.note, .write, .oval, .rect].contains(self) }
}

/// Where a pinned card sits in the window being used.
public enum PinPlace: String, Equatable, Sendable, CaseIterable { case top, bottom, left, right, topleft, topright, bottomleft, bottomright }

public enum MediaKey: String, Equatable, Sendable, CaseIterable { case play, next, previous, louder, quieter, mute }

/// One line of model output. Commands are deliberately tiny so the first one can run
/// a few tokens into the response.
/// How named boxes are arranged: one after another, round in a circle, or the first above the rest.
public enum Steps: String, Sendable { case flow, cycle, tree }

/// One value on a chart. `text` is the figure as it was written, with its currency or unit.
public struct ChartPoint: Equatable, Sendable {
    public let label: String, value: Double, text: String
    public init(label: String, value: Double, text: String) { self.label = label; self.value = value; self.text = text }
}

public enum Command: Equatable, Sendable {
    case click(Target, ClickKind)
    case hover(Target)
    case drag(Target, Target)
    /// A real mouse stroke in the front app, distinct from an overlay line.
    case stroke([CGPoint])
    case selectText(String)
    case replaceText(String, String)
    case type(String)
    case fill(Target, String)
    case key(String)
    case hold(String, Double)
    case scroll(ScrollDirection, Int, Target?)
    case open(String)
    case quit(String)
    case media(MediaKey)
    case url(String)
    case menu([String])
    case wait(Double)
    /// Wait up to some seconds for a change, looking no more often than every few seconds.
    case watch(Double, every: Double)
    case awaitText(String, timeout: Double)
    case display(Int)
    /// See the screen: one picture, or everything that happens over some seconds.
    case look(Double)
    case mark(MarkKind, Target, String)
    case line([CGPoint])
    /// A filled outline through the points.
    case area([CGPoint])
    case connect(Target, Target, String)
    /// An arrow between two shapes, by the words in them.
    case link(String, String, String)
    /// Steps laid out by the app: in order, or round in a circle.
    case flow([String], Steps)
    /// Real figures, plotted to scale by the app: a line, or bars.
    case chart([ChartPoint], bars: Bool)
    /// Rows of squares, for a game or a table. An empty string is an empty square.
    case cells([[String]])
    /// A clean sheet to draw and write on.
    case board(String)
    /// What follows is drawn on a canvas of its own, 400 by 400, which the app puts somewhere clear.
    case sketch(String)
    /// A titled list that stays at one side.
    case card(PinPlace, [String])
    case color(String, String?)
    case big(String)
    case count([String])
    case pick([String])
    case pin(String, PinPlace, String)
    case timer(Double, String)
    case pen(Double)
    case pause(Double)
    case clear
    case say(String)
    /// A line that is no command: the model thinking aloud, or answering without “done”.
    case prose(String)
    case ask(String)
    case confirm(String)
    case remember(String)
    case done(String)

    /// True when the command touches the user's apps, as opposed to talking or drawing.
    public var controlsMac: Bool {
        switch self {
        case .click, .hover, .drag, .stroke, .selectText, .replaceText, .type, .fill, .key, .hold, .scroll, .open, .quit, .media, .url, .menu: return true
        default: return false
        }
    }

    /// Needs nothing from the screen map, so it can still run after the front app or page has changed.
    public var aimless: Bool {
        switch self {
        case .type, .key, .hold, .open, .quit, .media, .url, .menu, .scroll(_, _, nil): return true
        default: return false
        }
    }

    /// Means the same whatever is in front, so the person can carry on using the Mac meanwhile.
    public var independent: Bool {
        switch self { case .open, .quit, .url, .media: return true; default: return false }
    }

    /// Draws above the screen rather than in an app, and makes something new instead of pointing at what is there.
    public var floats: Bool {
        switch self {
        case .sketch, .board, .flow, .chart, .cells, .line, .area: return true
        case .mark(let kind, .rect, _), .mark(let kind, .point, _): return !kind.points
        default: return false
        }
    }

    /// Moves the real pointer for as long as it runs, so it cannot share it with the person.
    public var usesPointer: Bool {
        switch self { case .drag, .stroke, .hover: return true; default: return false }
    }

    /// Short human-readable description for the activity list.
    public var summary: String {
        func name(_ t: Target) -> String {
            switch t {
            case .element(let id): return "#\(id)"
            case .point(let p): return "\(Int(p.x)),\(Int(p.y))"
            case .rect(let r): return "\(Int(r.midX)),\(Int(r.midY))"
            }
        }
        switch self {
        case .click(let t, .single): return "Click \(name(t))"
        case .click(let t, .double): return "Double-click \(name(t))"
        case .click(let t, .right): return "Right-click \(name(t))"
        case .click(let t, .shift): return "Shift-click \(name(t))"
        case .click(let t, .command): return "Command-click \(name(t))"
        case .hover(let t): return "Hover \(name(t))"
        case .drag(let a, let b): return "Drag \(name(a)) to \(name(b))"
        case .stroke(let points): return "Draw in the app through \(points.count) points"
        case .selectText(let phrase): return "Select “\(phrase.prefix(60))”"
        case .replaceText(let old, let new): return "Replace “\(old.prefix(40))” with “\(new.prefix(40))”"
        case .type(let s): return "Type “\(s.prefix(40))”"
        case .fill(let t, let s): return "Fill \(name(t)) with “\(s.prefix(40))”"
        case .key(let k): return "Press \(k)"
        case .hold(let k, _): return "Hold \(k)"
        case .scroll(let d, _, _): return "Scroll \(d.rawValue)"
        case .open(let a): return "Open \(a)"
        case .quit(let a): return "Close \(a)"
        case .media(let k):
            return ["play": "Play or pause", "next": "Next track", "previous": "Previous track", "louder": "Turn it up",
                    "quieter": "Turn it down", "mute": "Mute or unmute"][k.rawValue] ?? k.rawValue
        case .url(let u): return "Go to \(u)"
        case .menu(let p): return "Menu \(p.joined(separator: " › "))"
        case .wait: return "Wait"
        case .watch: return "Watch the screen"
        case .awaitText(let phrase, _): return "Watch for “\(phrase.prefix(60))”"
        case .display(let n): return "Look at display \(n)"
        case .look: return "Look closely"
        case .mark(let k, let t, _): return "Draw \(k.rawValue) at \(name(t))"
        case .line, .area: return "Draw"
        case .connect, .link: return "Draw an arrow"
        case .flow: return "Draw the steps"
        case .chart: return "Draw a chart"
        case .cells: return "Draw a grid"
        case .board(let s): return s.isEmpty ? "Open a board" : s
        case .sketch(let s): return s.isEmpty ? "Sketch" : "Sketch \(s)"
        case .card(_, let lines): return lines.first ?? "Show a card"
        case .color(let c, _): return "Use \(c)"
        case .clear: return "Clear drawings"
        case .big(let s): return s
        case .count: return "Count down"
        case .pick: return "Make a choice"
        case .pin(_, _, let s): return s
        case .timer(let s, let t): return "Start a \(Int(s)) second timer" + (t.isEmpty ? "" : " for \(t)")
        case .pen: return "Change the pen"
        case .pause: return "Pause"
        case .say(let s), .prose(let s), .ask(let s), .confirm(let s), .done(let s): return s
        case .remember(let s): return "Remember: \(s)"
        }
    }
}

public enum CommandParser {
    /// Parses one line. Lines that are not commands come back as `.prose`, so prose from a
    /// model that ignores the format is shown to the user and never executed.
    public static func parse(_ raw: String) -> Command? {
        var line = raw.trimmingCharacters(in: .whitespaces)
        if line.isEmpty || line.hasPrefix("```") { return nil }
        // Some models wrap commands in tags for tools they do not have. What is inside is still a command;
        // throwing it away would cost a whole extra turn.
        if let open = line.range(of: #"^<(antml:)?parameter\b[^>]*>"#, options: .regularExpression) {
            line.removeSubrange(open)
            if let close = line.range(of: #"</(antml:)?parameter>.*$"#, options: .regularExpression) { line.removeSubrange(close) }
            line = line.trimmingCharacters(in: .whitespaces)
            return line.isEmpty ? nil : parse(line)
        }
        if let close = line.range(of: #"(</(antml:)?(parameter|invoke)>\s*)+$"#, options: .regularExpression), close.lowerBound > line.startIndex {
            line.removeSubrange(close)
            return parse(line)
        }
        if line.range(of: #"^</?(antml:)?(invoke|parameter|function|tool)[\w:-]*\b"#, options: .regularExpression) != nil { return nil }
        for bullet in ["- ", "* ", "> "] where line.hasPrefix(bullet) { line.removeFirst(2) }
        if line.hasPrefix("`"), line.hasSuffix("`"), line.count > 2 { line = String(line.dropFirst().dropLast()) }

        let split = line.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
        guard let first = split.first else { return nil }
        let verb = first.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ":"))
        let rest = split.count > 1 ? String(split[1]).trimmingCharacters(in: .whitespaces) : ""
        // Spaces around typed words are part of the text: "type  and more" continues a sentence.
        if verb == "type", !rest.isEmpty, let at = raw.range(of: first) {
            let typed = raw[at.upperBound...].dropFirst().trimmingCharacters(in: .newlines)
            return .type(unescape(typed))
        }
        return command(verb, rest) ?? .prose(line)
    }

    private static func command(_ verb: String, _ rest: String) -> Command? {
        switch verb {
        case "click", "tap":
            return target(rest).map { t, how in
                .click(t, ["shift": .shift, "cmd": .command, "command": .command, "double": .double, "right": .right][how.lowercased()] ?? .single)
            }
        case "double", "doubleclick": return target(rest).map { .click($0.0, .double) }
        case "right", "rightclick": return target(rest).map { .click($0.0, .right) }
        case "hover": return target(rest).map { .hover($0.0) }
        case "drag":
            guard let (a, tail) = target(rest) else { return nil }
            let next = tail.hasPrefix("to ") ? String(tail.dropFirst(3)) : tail
            guard let (b, _) = target(next) else { return nil }
            return .drag(a, b)
        case "stroke":
            let parts = rest.split(separator: " ")
            guard (2...128).contains(parts.count) else { return nil }
            var points = [CGPoint]()
            for part in parts {
                guard let n = numbers(String(part)), n.count == 2 else { return nil }
                points.append(CGPoint(x: n[0], y: n[1]))
            }
            return .stroke(points)
        case "selecttext":
            let text = unquote(rest)
            return text.isEmpty ? nil : .selectText(text)
        case "replace":
            let pair = rest.components(separatedBy: " => ").map(unquote)
            guard pair.count == 2, !pair[0].isEmpty, !pair[1].isEmpty else { return nil }
            return .replaceText(pair[0], pair[1])
        case "type": return rest.isEmpty ? nil : .type(unescape(rest))
        case "fill":
            guard let (t, tail) = target(rest) else { return nil }
            return .fill(t, unescape(tail))
        case "key", "press":
            let combo = rest.lowercased().replacingOccurrences(of: " ", with: "")
            return KeyCombo(combo) == nil ? nil : .key(combo)
        case "scroll":
            let parts = rest.split(separator: " ", maxSplits: 2).map(String.init)
            guard let d = parts.first.flatMap({ ScrollDirection(rawValue: $0.lowercased()) }) else { return nil }
            let amount = parts.count > 1 ? Int(parts[1]) : nil
            let tail = amount == nil ? parts.dropFirst().joined(separator: " ") : (parts.count > 2 ? parts[2] : "")
            return .scroll(d, min(max(amount ?? 5, 1), 50), target(tail)?.0)
        case "open":
            let name = unquote(rest).trimmingCharacters(in: CharacterSet(charactersIn: "<>"))
            return name.isEmpty ? nil : .open(name)
        case "quit":
            let name = unquote(rest).trimmingCharacters(in: CharacterSet(charactersIn: "<>"))
            return name.isEmpty ? nil : .quit(name)
        case "media": return MediaKey(rawValue: rest.lowercased()).map { .media($0) }
        case "url", "goto": return rest.isEmpty || rest.contains(" ") ? nil : .url(unquote(rest))
        case "menu":
            let path = rest.components(separatedBy: ">").map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            return path.count < 2 ? nil : .menu(path)
        case "wait": return rest.isEmpty ? .wait(1) : finite(rest).map { .wait(min(max($0, 0), 10)) }
        case "awaittext":
            let parts = rest.split(separator: " ", maxSplits: 1)
            guard parts.count == 2, let duration = finite(String(parts[0])), duration > 0 else { return nil }
            let phrase = unquote(String(parts[1]))
            return phrase.isEmpty ? nil : .awaitText(phrase, timeout: min(duration, 3600))
        case "watch":
            let n = rest.split(separator: " ").map { finite(String($0)) }
            if n.contains(nil) { return nil }
            return .watch(min(max((n.first ?? 30)!, 1), 3600), every: n.count > 1 ? min(max(n[1]!, 0), 600) : 0)
        case "hold":
            let p = rest.split(separator: " ").map(String.init)
            guard let k = p.first?.lowercased(), KeyCombo(k) != nil else { return nil }
            guard let duration = p.count > 1 ? finite(p[1]) : 1.0 else { return nil }
            return .hold(k, min(max(duration, 0.05), 10))
        case "timer":
            let p = rest.split(separator: " ", maxSplits: 1).map(String.init)
            guard let s = p.first.flatMap(seconds), s > 0 else { return nil }
            return .timer(min(s, 86_400), p.count > 1 ? unquote(p[1]) : "")
        case "pen": return finite(rest).map { .pen(min(max($0, 1), 60)) }
        case "pause": return finite(rest).map { .pause(min(max($0, 0), 10)) }
        case "big": return .big(unquote(rest))
        case "count", "countdown":
            let parts = choices(rest)
            return parts.isEmpty ? nil : .count(Array(parts.prefix(12)))
        case "pick":
            let parts = choices(rest)
            return parts.count < 2 ? nil : .pick(parts)
        case "pin":
            let p = rest.split(separator: " ", maxSplits: 2).map(String.init)
            guard p.count >= 2, let place = PinPlace(rawValue: p[1].lowercased().replacingOccurrences(of: "-", with: "")) else { return nil }
            return .pin(p[0].lowercased(), place, p.count > 2 ? unquote(p[2]).replacingOccurrences(of: "\\n", with: "\n") : "")
        case "display": return Int(rest).flatMap { $0 > 0 ? .display($0) : nil }
        case "look": return rest.isEmpty ? .look(0) : finite(rest).map { .look(min(max($0, 0), 10)) }
        case "board": return .board(unquote(rest))
        case "sketch": return .sketch(unquote(rest))
        case "card":
            let p = rest.split(separator: " ", maxSplits: 1).map(String.init)
            guard p.count == 2, let place = PinPlace(rawValue: p[0].lowercased().replacingOccurrences(of: "-", with: "")) else { return nil }
            let lines = p[1].replacingOccurrences(of: "\\n", with: "|").split(separator: "|")
                .map { unquote($0.trimmingCharacters(in: .whitespaces)) }.filter { !$0.isEmpty }
            return lines.isEmpty ? nil : .card(place, Array(lines.prefix(9)))
        case "flow", "cycle", "tree":
            let parts = rest.replacingOccurrences(of: " -> ", with: "|").split(separator: "|")
                .map { unquote($0.trimmingCharacters(in: .whitespaces)) }.filter { !$0.isEmpty }
            return parts.count < 2 ? nil : .flow(Array(parts.prefix(8)), Steps(rawValue: verb) ?? .flow)
        case "chart", "bars":
            let points = rest.split(separator: rest.contains("|") ? "|" : ",").compactMap { figure(String($0)) }
            return points.count < 2 ? nil : .chart(Array(points.prefix(60)), bars: verb == "bars")
        case "cells":
            let rows = rest.split(separator: "|").map { row -> [String] in
                let row = row.trimmingCharacters(in: .whitespaces)
                let parts = row.contains(",") ? row.components(separatedBy: ",") : row.split(separator: " ").map(String.init)
                return parts.prefix(9).map { let c = unquote($0.trimmingCharacters(in: .whitespaces)); return ["-", ".", "_"].contains(c) ? "" : c }
            }.filter { !$0.isEmpty }
            return rows.count < 2 ? nil : .cells(Array(rows.prefix(9)))
        case "connect":
            if let arrow = rest.range(of: " -> ") {
                let from = unquote(rest[..<arrow.lowerBound].trimmingCharacters(in: .whitespaces)), tail = String(rest[arrow.upperBound...])
                let p = tail.split(separator: ":", maxSplits: 1).map { unquote($0.trimmingCharacters(in: .whitespaces)) }
                guard let to = p.first, !from.isEmpty, !to.isEmpty else { return nil }
                return .link(from, to, p.count > 1 ? p[1] : "")
            }
            guard let (a, tail) = target(rest), let (b, label) = target(tail.hasPrefix("to ") ? String(tail.dropFirst(3)) : tail) else { return nil }
            return .connect(a, b, unquote(label))
        case "arc":
            // Middle, radius, and optionally where to start and end in degrees. The top half unless told otherwise.
            let p = rest.split(whereSeparator: { $0 == " " || $0 == "," }).map { finite(String($0)) }
            guard p.count >= 3, !p.prefix(3).contains(nil), let r = p[2], r > 0 else { return nil }
            let a = p.count > 4 ? p[3] ?? 180 : 180, b = p.count > 4 ? p[4] ?? 360 : 360
            return .line((0...24).map { i in
                let t = (a + (b - a) * Double(i) / 24) * .pi / 180
                return CGPoint(x: p[0]! + cos(t) * r, y: p[1]! + sin(t) * r)
            })
        case "line", "area":
            let pts = rest.split(separator: " ").compactMap { numbers(String($0)) }
                .filter { $0.count == 2 }.map { CGPoint(x: $0[0], y: $0[1]) }
            if verb == "area" { return pts.count < 3 ? nil : .area(pts) }
            return pts.count < 2 ? nil : .line(pts)
        case "color", "colour":
            let p = rest.lowercased().components(separatedBy: " on ")
            guard let fg = p.first, !fg.isEmpty, fg.split(separator: " ").count <= 2 else { return nil }
            return .color(fg, p.count > 1 ? p[1] : nil)
        case "clear": return rest.isEmpty || rest == "all" ? .clear : nil
        case "say": return rest.isEmpty ? nil : .say(unquote(rest))
        case "ask": return rest.isEmpty ? nil : .ask(unquote(rest))
        case "confirm": return rest.isEmpty ? nil : .confirm(unquote(rest))
        case "remember": return rest.isEmpty ? nil : .remember(unquote(rest))
        case "done": return .done(unquote(rest))
        default:
            // Models often reach for "label" when they want text beside something.
            guard let kind = verb == "label" ? .note : verb == "text" ? .write : MarkKind(rawValue: verb), var (t, label) = target(rest) else { return nil }
            // “oval 540,260 200,160 head”: a corner and a size, with a space where the comma should be.
            if case .point(let p) = t, let size = numbers(String(label.prefix { $0 != " " })), size.count == 2, size[0] > 0, size[1] > 0 {
                t = .rect(CGRect(x: p.x, y: p.y, width: size[0], height: size[1]))
                label = label.drop { $0 != " " }.trimmingCharacters(in: .whitespaces)
            }
            return .mark(kind, t, unquote(label).replacingOccurrences(of: "\\n", with: "\n"))
        }
    }

    /// “2007 £2.00”, “2007: 2.00” or “Rent 1.2k”: a name, then its value.
    private static func figure(_ s: String) -> ChartPoint? {
        let words = s.split(separator: " ").map(String.init)
        guard words.count > 1, let text = words.last else { return nil }
        let bare = text.lowercased().filter { !"£$€¥%~,+".contains($0) }
        let sizes: [(String, Double)] = [("bn", 1e9), ("k", 1e3), ("m", 1e6), ("b", 1e9)]
        let size = sizes.first { bare.hasSuffix($0.0) }
        guard let n = finite(String(bare.dropLast(size?.0.count ?? 0))) else { return nil }
        let label = unquote(words.dropLast().joined(separator: " ")).trimmingCharacters(in: CharacterSet(charactersIn: ": "))
        return label.isEmpty ? nil : ChartPoint(label: label, value: n * (size?.1 ?? 1), text: text)
    }

    private static func finite(_ text: String) -> Double? {
        guard let value = Double(text), value.isFinite else { return nil }
        return value
    }

    /// Seconds or a colon-separated duration.
    private static func seconds(_ s: String) -> Double? {
        let p = s.split(separator: ":", omittingEmptySubsequences: false).map { finite(String($0)) }
        return p.contains(nil) || p.count > 3 ? nil : p.reduce(0) { $0 * 60 + $1! }
    }

    private static func choices(_ s: String) -> [String] {
        s.split(separator: s.contains("|") ? "|" : ",").map { unquote($0.trimmingCharacters(in: .whitespaces)) }.filter { !$0.isEmpty }
    }

    /// Reads a target from the front of the text: `12`, `[12]`, `#12`, `640,400` or `x,y,w,h`.
    static func target(_ text: String) -> (Target, String)? {
        let s = text.trimmingCharacters(in: .whitespaces)
        let head = String(s.prefix { $0 != " " })
        guard !head.isEmpty else { return nil }
        let tail = s.dropFirst(head.count).trimmingCharacters(in: .whitespaces)
        let cleaned = head.trimmingCharacters(in: CharacterSet(charactersIn: "[]()#:"))
        guard let n = numbers(cleaned) else { return nil }
        switch n.count {
        case 1:
            guard n[0] >= 0, n[0] < 1e9, n[0] == n[0].rounded() else { return nil }
            return (.element(Int(n[0])), tail)
        case 2: return (.point(CGPoint(x: n[0], y: n[1])), tail)
        case 4: return (.rect(CGRect(x: n[0], y: n[1], width: n[2], height: n[3])), tail)
        default: return nil
        }
    }

    private static func numbers(_ s: String) -> [Double]? {
        let parts = s.split(separator: ",", omittingEmptySubsequences: false)
        let values = parts.compactMap { Double($0) }.filter { $0.isFinite && abs($0) < 1e9 }
        return values.count == parts.count && !values.isEmpty ? values : nil
    }

    static func unquote(_ s: String) -> String {
        guard s.count >= 2, let f = s.first, f == s.last, f == "\"" else { return s }
        return String(s.dropFirst().dropLast())
    }

    static func unescape(_ s: String) -> String {
        var out = "", escaped = false
        for c in unquote(s) {
            if escaped {
                switch c {
                case "n": out.append("\n")
                case "t": out.append("\t")
                case "\\": out.append("\\")
                case "\"": out.append("\"")
                default: out.append("\\"); out.append(c)
                }
                escaped = false
            } else if c == "\\" { escaped = true } else { out.append(c) }
        }
        if escaped { out.append("\\") }
        return out
    }
}

/// Turns streamed text into commands as soon as each line is complete.
public struct CommandStream {
    private var buffer = ""
    private var thinking = false

    public init() {}

    public mutating func feed(_ delta: String) -> [Command] {
        buffer += delta
        var out: [Command] = []
        while let nl = buffer.firstIndex(where: \.isNewline) {
            let line = String(buffer[..<nl])
            buffer.removeSubrange(...nl)
            if let c = take(line) { out.append(c) }
        }
        return out
    }

    public mutating func finish() -> [Command] {
        defer { buffer = ""; thinking = false }
        return take(buffer).map { [$0] } ?? []
    }

    /// Drops inline `<think>` blocks that some local models emit.
    private mutating func take(_ line: String) -> Command? {
        var text = line
        if thinking {
            guard let end = text.range(of: "</think>") else { return nil }
            thinking = false
            text = String(text[end.upperBound...])
        }
        while let start = text.range(of: "<think>") {
            if let end = text.range(of: "</think>", range: start.upperBound..<text.endIndex) {
                text.removeSubrange(start.lowerBound..<end.upperBound)
            } else {
                thinking = true
                text = String(text[..<start.lowerBound])
            }
        }
        return CommandParser.parse(text)
    }
}
