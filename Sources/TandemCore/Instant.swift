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
        case quitApp(String)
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
        let original = plain(text)
        // Literal dictation preserves capitalisation, punctuation and trailing "please".
        if original.lowercased().hasPrefix("type ") || original.lowercased().hasPrefix("write \"") {
            let body = CommandParser.unquote(String(original.drop { $0 != " " }.dropFirst()))
            return body.isEmpty ? nil : .run([.type(body)])
        }
        for p in ["google ", "search google for ", "search the web for ", "search youtube for ", "youtube "]
            where original.lowercased().hasPrefix(p) {
            let words = original.dropFirst(p.count).trimmingCharacters(in: CharacterSet(charactersIn: " .!?\n"))
            guard !words.isEmpty, !chained(words.lowercased()), !apps.contains(words.lowercased().split(separator: " ")[0].description) else { return nil }
            return .run([.url(searchURL(words, video: p.contains("youtube")))])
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
        if let k = media[t] { return .run([.media(k)]) }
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
        for p in ["close ", "quit ", "exit "] where t.hasPrefix(p) {
            var rest = String(t.dropFirst(p.count))
            for lead in ["the ", "my "] where rest.hasPrefix(lead) { rest.removeFirst(lead.count) }
            if rest.hasSuffix(" app") { rest.removeLast(4) }
            return rest.isEmpty || chained(rest) || loose.contains(rest) ? nil : .quitApp(rest)
        }
        for p in ["go to ", "open ", "visit "] where t.hasPrefix(p) {
            let rest = String(t.dropFirst(p.count))
            if !rest.contains(" "), rest.range(of: #"^[a-z0-9-]+(\.[a-z0-9-]+)*\.[a-z]{2,}(/\S*)?$"#, options: .regularExpression) != nil {
                return .run([.url(String(phrase.dropFirst(p.count).prefix(rest.count)))])
            }
        }
        if t.hasPrefix("go to "), let site = sites[String(t.dropFirst(6))] { return .run([.url(site)]) }
        for p in ["open up ", "open ", "launch ", "switch to ", "bring up ", "start "] where t.hasPrefix(p) {
            var rest = String(t.dropFirst(p.count))
            for lead in ["the ", "my "] where rest.hasPrefix(lead) { rest.removeFirst(lead.count) }
            if rest.hasSuffix(" app") { rest.removeLast(4) }
            return rest.isEmpty || chained(rest) || loose.contains(rest) ? nil : .openApp(rest)
        }
        return nil
    }

    /// Not the name of anything: the rest of the sentence is still to come, or was not heard.
    private static let loose: Set<String> = ["the", "a", "an", "my", "this", "that", "it", "your", "last", "other", "and", "to", "up"]

    /// The sentence stops where nobody would stop, so more is coming.
    public static func unfinished(_ text: String) -> Bool {
        guard let last = text.lowercased().split(whereSeparator: { !$0.isLetter && $0 != "'" }).last else { return false }
        return ["and", "then", "the", "a", "an", "to", "of", "for", "with", "in", "on", "at", "from", "my", "your", "this", "or", "but", "so",
                "um", "uh", "like", "called", "saying", "says", "is", "please", "can", "you", "open", "close", "click", "type", "write", "sketch", "draw"].contains(String(last))
    }

    // MARK: Several at once

    private static let fillers = ["please ", "can you ", "could you ", "would you ", "will you ", "ok ", "okay ", "now ", "um ", "uh ",
                                  "so ", "and ", "then ", "also ", "just ", "quickly ", "hey tandem ", "tandem ", "hey ", "go ahead and ",
                                  "i want you to ", "i need you to ", "let's ", "right "]

    /// The request without the words people wrap around it when they talk.
    static func plain(_ text: String) -> String {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines), found = true
        while found {
            found = false
            for f in fillers {
                let bare = String(f.dropLast()), low = s.lowercased()
                for lead in [f, bare + ", "] where low.hasPrefix(lead) && s.count > lead.count {
                    s = String(s.dropFirst(lead.count)).trimmingCharacters(in: .whitespaces)
                    found = true
                    break
                }
            }
        }
        return s
    }

    /// Everything a request asks for, when all of it can be done without a model: “open Notes, close Safari and turn it up”.
    /// `isApp` says whether a name is an installed app, so an unknown one is never guessed at.
    /// `drawing` says whether Tandem has something on the screen. Then “close that” means the drawing, not the page under it.
    public static func plan(_ text: String, drawing: Bool = false, isApp: (String) -> Bool) -> [Action]? {
        let bare = plain(text).lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " .!?,\n"))
        if drawing, dismissals.contains(bare) { return [.run([.clear])] }
        // “Let’s play…” is the start of a game, not the play button.
        if bare == "play", text.lowercased().replacingOccurrences(of: "’", with: "'").contains("let's") { return nil }
        func known(_ a: Action) -> Action? {
            switch a {
            case .openApp(let name): return isApp(name) ? a : sites[name].map { .run([.url($0)]) }
            case .quitApp(let name): return isApp(name) ? a : nil
            default: return a
            }
        }
        let whole = plain(text)
        // Dictation keeps its own “and”, up to an instruction to press something.
        func steps(_ s: String) -> [String] {
            var out: [String] = [], rest = s
            while !rest.isEmpty {
                let typing = rest.lowercased().hasPrefix("type ")
                let pattern = typing ? #",? (and then|and|then) (?=(press|hit) )"# : #",? (and then|and|then) |, "#
                guard let cut = rest.range(of: pattern, options: [.regularExpression, .caseInsensitive]) else { out.append(rest); break }
                out.append(String(rest[..<cut.lowerBound]))
                rest = plain(String(rest[cut.upperBound...]))
            }
            return out
        }
        let parts = steps(whole)
        if parts.count == 1 { return parse(whole).flatMap(known).map { [$0] } }
        // Replacements and searches can contain “and” too.
        if whole.lowercased().hasPrefix("replace ") || parts.count > 8 { return nil }
        var out: [Action] = [], verb = ""
        for part in parts {
            var action = parse(part).flatMap(known)
            // “open Notes and Safari” means both.
            if action == nil, !verb.isEmpty { action = parse(verb + " " + part).flatMap(known) }
            guard let action else { return nil }
            switch action {
            case .openApp: verb = "open"
            case .quitApp: verb = "close"
            case .run, .clickLabel: verb = ""
            default: return nil
            }
            out.append(action)
        }
        return out
    }

    private static let dismissals: Set<String> = {
        var out: Set = ["close", "close up", "clear up", "done with that", "that's enough", "no more drawing"]
        for verb in ["close", "clear", "remove", "hide", "delete", "get rid of", "dismiss"] {
            for thing in ["it", "that", "this", "that one", "them", "those"] { out.insert("\(verb) \(thing)") }
            for lead in ["the ", "that ", "this ", "your ", ""] {
                for thing in ["drawing", "drawings", "diagram", "sketch", "chart", "graph", "pie chart", "bar chart", "line chart", "timeline", "table", "mind map", "card", "picture", "board", "grid", "game"] { out.insert("\(verb) \(lead)\(thing)") }
            }
        }
        return out
    }()

    private static let apps: Set<String> = ["chrome", "drive", "docs", "sheets", "maps", "music", "calendar", "earth", "meet", "slides"]

    static func searchURL(_ words: String, video: Bool) -> String {
        let q = words.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        return (video ? "youtube.com/results?search_query=" : "google.com/search?q=") + q
    }

    /// Names people use as if they were apps.
    public static let sites: [String: String] = [
        "youtube": "youtube.com", "google": "google.com", "gmail": "mail.google.com", "google docs": "docs.google.com",
        "google drive": "drive.google.com", "google maps": "maps.google.com", "google calendar": "calendar.google.com",
        "github": "github.com", "reddit": "reddit.com", "twitter": "x.com", "x": "x.com", "netflix": "netflix.com",
        "amazon": "amazon.com", "wikipedia": "wikipedia.org", "instagram": "instagram.com", "facebook": "facebook.com",
        "linkedin": "linkedin.com", "twitch": "twitch.tv", "chatgpt": "chatgpt.com", "claude": "claude.ai", "whatsapp": "web.whatsapp.com",
        "tiktok": "tiktok.com", "spotify": "open.spotify.com", "notion": "notion.so", "figma": "figma.com",
    ]

    private static let media: [String: MediaKey] = [
        "play": .play, "pause": .play, "unpause": .play, "resume": .play, "pause it": .play, "play it": .play,
        "pause the video": .play, "pause video": .play, "pause this video": .play, "stop the video": .play, "play the video": .play,
        "play video": .play, "play this video": .play, "resume the video": .play, "unpause the video": .play, "pause the song": .play,
        "pause this": .play, "pause the music": .play, "play music": .play, "play the music": .play, "pause music": .play, "stop the music": .play,
        "next song": .next, "next track": .next, "skip song": .next, "skip this song": .next, "previous song": .previous, "previous track": .previous,
        "volume up": .louder, "turn it up": .louder, "louder": .louder, "turn up the volume": .louder, "turn the volume up": .louder,
        "volume down": .quieter, "turn it down": .quieter, "quieter": .quieter, "turn down the volume": .quieter, "turn the volume down": .quieter,
        "mute": .mute, "unmute": .mute, "mute it": .mute,
    ]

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
        "open a new tab": ["cmd+t"], "close tab": ["cmd+w"], "close the tab": ["cmd+w"], "close it": ["cmd+w"], "close this": ["cmd+w"], "close that": ["cmd+w"],
        "close window": ["cmd+w"], "close the window": ["cmd+w"], "close this window": ["cmd+w"], "close all windows": ["cmd+option+w"],
        "quit": ["cmd+q"], "quit this": ["cmd+q"], "quit this app": ["cmd+q"], "close this app": ["cmd+q"], "close the app": ["cmd+q"],
        "press enter": ["return"], "hit enter": ["return"], "press return": ["return"], "minimise": ["cmd+m"], "minimize this": ["cmd+m"],
        "exit full screen": ["ctrl+cmd+f"], "save it": ["cmd+s"], "save this": ["cmd+s"], "paste it": ["cmd+v"], "copy this": ["cmd+c"],
        "close this tab": ["cmd+w"], "close that tab": ["cmd+w"],
        // “Tab” is often heard as “top”.
        "close the top": ["cmd+w"], "close that top": ["cmd+w"], "close this top": ["cmd+w"], "open new top": ["cmd+t"], "open a new top": ["cmd+t"],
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
