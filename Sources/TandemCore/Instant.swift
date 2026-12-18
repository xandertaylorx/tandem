import Foundation

/// Everyday requests that need no model at all. These run in milliseconds, offline.
public enum Instant {
    public enum Action: Equatable, Sendable {
        case run([Command])
        case clickLabel(String)
        case openApp(String)
        case showNumbers
        case stop
    }

    public static func parse(_ text: String) -> Action? {
        let original = text.trimmingCharacters(in: CharacterSet(charactersIn: " .!?\n"))
        var t = original.lowercased()
        for p in ["please ", "can you ", "could you ", "ok ", "okay ", "now "] where t.hasPrefix(p) { t.removeFirst(p.count) }
        if t.hasSuffix(" please") { t.removeLast(7) }

        if ["stop", "cancel", "stop it", "never mind", "nevermind", "abort"].contains(t) { return .stop }
        if ["show numbers", "number the screen", "show labels"].contains(t) { return .showNumbers }
        if let keys = shortcuts[t] { return .run(keys.map { .key($0) }) }
        if let c = scrolls[t] { return .run([c]) }
        if ["clear", "clear drawings", "clear the screen", "remove drawings", "hide numbers", "clear marks"].contains(t) {
            return .run([.clear])
        }
        if t.hasPrefix("press ") {
            let combo = t.dropFirst(6).replacingOccurrences(of: " plus ", with: "+").replacingOccurrences(of: " ", with: "+")
            return KeyCombo(combo) == nil ? nil : .run([.key(combo)])
        }
        if t.hasPrefix("type ") || t.hasPrefix("write \"") {
            let body = String(original.suffix(t.count)).drop { $0 != " " }.dropFirst()
            return body.isEmpty ? nil : .run([.type(CommandParser.unquote(String(body)))])
        }
        if t.hasPrefix("click ") {
            var rest = String(t.dropFirst(6))
            if rest.hasPrefix("on ") { rest.removeFirst(3) }
            if rest.hasPrefix("the ") { rest.removeFirst(4) }
            if rest.hasSuffix(" button") { rest.removeLast(7) }
            return rest.isEmpty || chained(rest) ? nil : .clickLabel(rest)
        }
        for p in ["go to ", "open ", "visit "] where t.hasPrefix(p) {
            let rest = String(t.dropFirst(p.count))
            if !rest.contains(" "), rest.range(of: #"^[a-z0-9-]+(\.[a-z0-9-]+)*\.[a-z]{2,}(/\S*)?$"#, options: .regularExpression) != nil {
                return .run([.url(rest)])
            }
        }
        for p in ["open ", "launch ", "switch to ", "start "] where t.hasPrefix(p) {
            var rest = String(t.dropFirst(p.count))
            if rest.hasSuffix(" app") { rest.removeLast(4) }
            return rest.isEmpty || chained(rest) ? nil : .openApp(rest)
        }
        return nil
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
