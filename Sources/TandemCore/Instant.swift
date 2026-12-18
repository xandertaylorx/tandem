import CoreGraphics
import Foundation

/// Everyday requests that need no model at all. These run in milliseconds, offline.
public enum Instant {
    public enum Action: Equatable, Sendable {
        case run([Command])
        case clickLabel(String)
        case markLabel(MarkKind, String)
        case watchText(String)
        case openApp(String)
        case showNumbers
        case grid(GridAction)
        case stop
    }

    public enum GridAction: Equatable, Sendable {
        case show, back, hide
        case zoom(Int)
        case click(Int, ClickKind)
    }

    /// The same geometry drives rendering and hit testing, including on displays with negative origins.
    public static func cell(_ number: Int, in area: CGRect) -> CGRect? {
        guard (1...9).contains(number), !area.isEmpty else { return nil }
        let width = area.width / 3, height = area.height / 3
        return CGRect(x: area.minX + CGFloat((number - 1) % 3) * width,
                      y: area.minY + CGFloat((number - 1) / 3) * height, width: width, height: height)
    }

    public static func cellNumber(_ phrase: String) -> Int? {
        let words = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine"]
        if let i = words.firstIndex(of: phrase) { return i + 1 }
        guard let n = Int(phrase), (1...9).contains(n) else { return nil }
        return n
    }

    public static func parse(_ text: String) -> Action? {
        var original = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for p in ["please ", "can you ", "could you ", "ok ", "okay ", "now "] where original.lowercased().hasPrefix(p) {
            original.removeFirst(p.count)
        }
        // Literal dictation preserves capitalisation, punctuation and trailing "please".
        if original.lowercased().hasPrefix("type ") || original.lowercased().hasPrefix("write \"") {
            let body = CommandParser.unquote(String(original.drop { $0 != " " }.dropFirst()))
            return body.isEmpty ? nil : .run([.type(body)])
        }
        let phrase = original.trimmingCharacters(in: CharacterSet(charactersIn: " .!?\n"))
        var t = phrase.lowercased()
        if t.hasSuffix(" please") { t.removeLast(7) }

        if ["stop", "cancel", "stop it", "never mind", "nevermind", "abort"].contains(t) { return .stop }
        if ["show numbers", "number the screen", "show labels"].contains(t) { return .showNumbers }
        if ["show grid", "show the grid", "reset grid", "mouse grid"].contains(t) { return .grid(.show) }
        if ["grid back", "zoom out grid"].contains(t) { return .grid(.back) }
        if ["hide grid", "close grid", "clear grid"].contains(t) { return .grid(.hide) }
        for p in ["grid ", "zoom grid ", "click grid ", "double click grid ", "right click grid "] where t.hasPrefix(p) {
            guard let n = cellNumber(String(t.dropFirst(p.count))) else { return nil }
            if p.contains("click") { return .grid(.click(n, p.hasPrefix("double") ? .double : p.hasPrefix("right") ? .right : .single)) }
            return .grid(.zoom(n))
        }
        if let keys = shortcuts[t] { return .run(keys.map { .key($0) }) }
        if let c = scrolls[t] { return .run([c]) }
        if ["clear", "clear drawings", "clear the screen", "remove drawings", "hide numbers", "clear marks"].contains(t) {
            return .run([.clear])
        }
        if t.hasPrefix("press ") {
            let combo = t.dropFirst(6).replacingOccurrences(of: " plus ", with: "+").replacingOccurrences(of: " ", with: "+")
            return KeyCombo(combo) == nil ? nil : .run([.key(combo)])
        }
        if t.hasPrefix("select text ") {
            let words = CommandParser.unquote(String(phrase.dropFirst(12)))
            return words.isEmpty || chained(words.lowercased()) ? nil : .run([.selectText(words)])
        }
        if t.hasPrefix("replace "), let divider = original.range(of: " with ", options: .caseInsensitive) {
            let old = CommandParser.unquote(String(original[..<divider.lowerBound].dropFirst(8)))
            let new = CommandParser.unquote(String(original[divider.upperBound...]))
            guard !old.isEmpty, !new.isEmpty, !chained(t), !new.lowercased().contains(" with ") else { return nil }
            return .run([.replaceText(old, new)])
        }
        for p in ["watch for text ", "tell me when you see the text ", "alert me when you see the text "] where t.hasPrefix(p) {
            let words = CommandParser.unquote(String(phrase.dropFirst(p.count)))
            return words.isEmpty || chained(words.lowercased()) ? nil : .watchText(words)
        }
        for (p, kind) in [("circle ", MarkKind.circle), ("point to ", .arrow), ("highlight ", .highlight), ("box ", .box)]
            where t.hasPrefix(p) {
            let label = targetLabel(String(t.dropFirst(p.count)))
            return label.isEmpty || chained(label) ? nil : .markLabel(kind, label)
        }
        if t.hasPrefix("click ") {
            let rest = targetLabel(String(t.dropFirst(6)))
            return rest.isEmpty || chained(rest) ? nil : .clickLabel(rest)
        }
        for p in ["go to ", "open ", "visit "] where t.hasPrefix(p) {
            let rest = String(t.dropFirst(p.count))
            if !rest.contains(" "), rest.range(of: #"^[a-z0-9-]+(\.[a-z0-9-]+)*\.[a-z]{2,}(/\S*)?$"#, options: .regularExpression) != nil {
                return .run([.url(String(phrase.dropFirst(p.count).prefix(rest.count)))])
            }
        }
        for p in ["open ", "launch ", "switch to ", "start "] where t.hasPrefix(p) {
            var rest = String(t.dropFirst(p.count))
            if rest.hasSuffix(" app") { rest.removeLast(4) }
            return rest.isEmpty || chained(rest) ? nil : .openApp(rest)
        }
        return nil
    }

    private static func targetLabel(_ raw: String) -> String {
        var label = raw
        for prefix in ["on ", "the "] where label.hasPrefix(prefix) { label.removeFirst(prefix.count) }
        if label.hasSuffix(" button") { label.removeLast(7) }
        if label.hasPrefix("number "), Int(label.dropFirst(7)) != nil { label.removeFirst(7) }
        return CommandParser.unquote(label)
    }

    /// Requests with more than one step go to the model.
    private static func chained(_ s: String) -> Bool {
        [" and ", " then ", ", "].contains { s.contains($0) }
    }

    private static let shortcuts: [String: [String]] = [
        "up": ["up"], "down": ["down"], "left": ["left"], "right": ["right"],
        "go back": ["cmd+["], "back": ["cmd+["], "go forward": ["cmd+]"], "new tab": ["cmd+t"],
        "open a new tab": ["cmd+t"], "close tab": ["cmd+w"], "close this tab": ["cmd+w"],
        "reopen tab": ["cmd+shift+t"], "next tab": ["ctrl+tab"], "previous tab": ["ctrl+shift+tab"],
        "new window": ["cmd+n"], "undo": ["cmd+z"], "undo that": ["cmd+z"], "redo": ["cmd+shift+z"],
        "copy": ["cmd+c"], "copy that": ["cmd+c"], "paste": ["cmd+v"], "cut": ["cmd+x"],
        "select all": ["cmd+a"], "copy all": ["cmd+a", "cmd+c"], "save": ["cmd+s"], "find": ["cmd+f"],
        "bold that": ["cmd+b"], "italicize that": ["cmd+i"], "underline that": ["cmd+u"],
        "select this line": ["cmd+left", "cmd+shift+right"], "select previous word": ["option+shift+left"],
        "select next word": ["option+shift+right"], "start of line": ["cmd+left"], "end of line": ["cmd+right"],
        "new line": ["return"], "new paragraph": ["return", "return"], "paste without formatting": ["cmd+shift+option+v"],
        "refresh": ["cmd+r"], "reload": ["cmd+r"], "minimize": ["cmd+m"], "hide this": ["cmd+h"],
        "full screen": ["ctrl+cmd+f"], "zoom in": ["cmd+="], "zoom out": ["cmd+-"], "spotlight": ["cmd+space"],
        "switch app": ["cmd+tab"], "escape": ["escape"], "page down": ["pagedown"], "page up": ["pageup"],
    ]

    private static let scrolls: [String: Command] = [
        "scroll": .scroll(.down, 8, nil), "scroll down": .scroll(.down, 8, nil), "scroll up": .scroll(.up, 8, nil),
        "keep scrolling": .scroll(.down, 8, nil), "scroll down a lot": .scroll(.down, 25, nil),
        "scroll up a lot": .scroll(.up, 25, nil), "scroll down a little": .scroll(.down, 3, nil),
        "scroll up a little": .scroll(.up, 3, nil), "scroll left": .scroll(.left, 8, nil),
        "scroll right": .scroll(.right, 8, nil), "scroll to the top": .scroll(.top, 1, nil),
        "scroll to top": .scroll(.top, 1, nil), "scroll to the bottom": .scroll(.bottom, 1, nil),
        "scroll to bottom": .scroll(.bottom, 1, nil),
    ]
}
