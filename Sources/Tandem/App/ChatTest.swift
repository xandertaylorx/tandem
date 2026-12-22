import AppKit
import SwiftUI
import TandemCore

/// Development only: `--chat-shots <folder>` saves pictures of the chat window, `--chat-test` holds a real conversation in a
/// folder of its own. Neither takes the keyboard or touches your chats.
@MainActor
enum ChatTest {
    private static func model(_ settings: Settings) -> ChatModel {
        ChatModel(settings: settings, store: ChatStore(folder: FileManager.default.temporaryDirectory.appendingPathComponent("tandem-chat-\(UUID().uuidString)")))
    }

    private static let sample = """
    Yes, and it’s a **lovely** place to start. Three things matter most:

    1. Keep the starter warm, around 25 °C
    2. Feed it at the same time every day
    3. Use it when it has *doubled*

    | Flour | Water | Rise |
    |---|---|---|
    | 500 g | 350 g | 4 hours |
    | 1 kg | 700 g | 5 hours |

    To scale it, work out `water / flour`:

    ```swift
    let water = flour * 0.7
    print("Use \\(water) g")
    ```

    > A slack dough is not a failed dough.
    """

    /// Something to read, a little different each time.
    static func long(_ i: Int) -> String { "Answer \(i). " + sample + "\n\n" + String(repeating: "It goes on for a while, with **some** weight and `a word` of code. ", count: 4) }

    private static let drawings: [(String, String, String)] = [
        ("pie", "Make a pie chart of my month: rent £900, food £300, travel £120, fun £85.", "Rent takes well over half of it.\n\n```draw\nboard My month\npie Rent £900 | Food £300 | Travel £120 | Fun £85\n```\n\nIf you want to save, **food** is the easiest place to start: £10 less a week is about £520 a year."),
        ("cycle", "Draw the water cycle and explain it simply.", "```draw\nboard The water cycle\ncycle Sea | Vapour | Clouds | Rain | Rivers\n```\n\nThe sun warms the sea and some of it rises as vapour. High up it cools into clouds, falls as rain, and runs back down rivers to the sea."),
        ("lines", "Compare the populations of the UK, France and Italy since 1980.", "The UK caught up with France, while Italy has been shrinking since about 2015. These are from memory, in millions, so check them before you rely on them.\n\n```draw\nboard Population in millions\nlines 1980, 1990, 2000, 2010, 2020 | UK 56, 57, 59, 63, 67 | France 55, 58, 61, 65, 68 | Italy 56, 57, 57, 60, 59\n```"),
        ("mind", "Make a mind map for a weekend in Lisbon.", "```draw\nboard Weekend in Lisbon\nmind Lisbon | See: Belém, Alfama | Eat: Custard tarts, Sardines | Do: Tram 28, Fado night | Pack: Good shoes, Sun cream\n```\n\nStart in Alfama early, before it gets busy."),
        ("fox", "Draw me a fox.", "```draw\nsketch Fox\ncolor orange\narea 30,180 40,20 170,100\narea 370,180 360,20 230,100\noval 20,70,360,320\ncolor white\noval 100,220,200,150\ncolor black\noval 108,170,34,42\noval 258,170,34,42\noval 172,240,56,36\nline 200,276 200,298 182,312 160,308\nline 200,298 218,312 240,308\n```\n\nThere you go."),
    ]

    private static func codes() -> Chat {
        var c = Chat(); c.title = "Debounce a search box"
        c.messages = [.init(role: .user, text: "How do I wait until someone stops typing before I search? TypeScript, and the same in Python and SQL please."), .init(role: .assistant, text: """
        Keep one timer, and start it again on every key press:

        ```ts
        // Runs `fn` once things have been quiet for a while.
        export function debounce<T extends unknown[]>(fn: (...args: T) => void, wait = 250) {
          let timer: ReturnType<typeof setTimeout> | undefined;
          return (...args: T) => {
            clearTimeout(timer);
            timer = setTimeout(() => fn(...args), wait);
          };
        }
        ```

        In Python, with `asyncio`:

        ```python
        class Debounce:
            \"\"\"Waits for a pause before it calls back.\"\"\"
            def __init__(self, wait: float = 0.25):
                self.wait, self.task = wait, None

            async def later(self, call, *args):
                await asyncio.sleep(self.wait)
                return call(*args)  # nobody typed again
        ```

        And the search itself:

        ```sql
        SELECT id, title FROM papers
        WHERE title ILIKE '%' || $1 || '%' ORDER BY added DESC LIMIT 20;
        ```
        """, model: "Haiku")]
        return c
    }

    private static func news(_ open: Bool) -> Chat {
        var c = Chat(); c.title = "Whitby tides"
        let words = "High water at Whitby is at about **4:10 pm** today, so the beach is widest around ten in the morning ([Tide Times](https://www.example.com/whitby)). It should stay dry, with a light wind from the west ([Harbour Office](https://harbour.example.org/today)).\n\nWrap up: it’s only 6 °C."
        var s = Step(.web("tides at Whitby today")); s.state = .done
        s.links = [.init(title: "Whitby tide times, today and this week", url: "https://www.example.com/whitby"), .init(title: "Harbour notices", url: "https://harbour.example.org/today"), .init(title: "Yorkshire coast weather", url: "https://weather.example.net/coast")]
        var p = Step(.page("https://harbour.example.org/today")); p.state = .done; p.links = [.init(title: "Harbour notices", url: "https://harbour.example.org/today")]
        if open { s.output = nil; s.state = .failed }
        c.messages = [.init(role: .user, text: "When is high tide in Whitby today, and will it rain?"), .init(role: .assistant, text: words, model: "Haiku")]
        c.messages[1].parts = [Chat.Part(step: s), Chat.Part(step: p), Chat.Part(text: words)]
        return c
    }

    static func shots(_ dir: String, _ settings: Settings, only: String? = nil) async {
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        for (look, name) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] where only == nil || only == look {
            NSApp.appearance = NSAppearance(named: name)
            let m = model(settings), c = ChatWindow(model: m, voice: Voice(), openSettings: {}), w = c.make()
            w.appearance = NSAppearance(named: name)
            @MainActor func save(_ file: String) {
                guard let v = w.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
                v.cacheDisplay(in: v.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(file)-\(look).png"))
            }
            func made(_ title: String, _ days: Double, _ messages: [Chat.Message]) -> Chat {
                var c = Chat(); c.title = title; c.updated = Date(timeIntervalSinceNow: -days * 86_400); c.messages = messages; return c
            }
            let bread = made("How do I start baking sourdough?", 0, [.init(role: .user, text: "How do I start baking sourdough?"), .init(role: .assistant, text: sample, model: "Haiku")])
            let others = [made("Names for a sailing boat", 0.01, []), made("Explain compound interest", 1, []), made("Packing list for Lisbon in the spring", 3, []), made("Birthday speech", 30, [])]
            // Behind everything, and never the window being typed in.
            w.orderBack(nil)
            m.preview(others, nil)
            for i in 1...4 { try? await Task.sleep(for: .milliseconds(i == 4 ? 1500 : 110)); save("welcome-\(i)") }
            m.preview([bread] + others, bread.id)
            try? await Task.sleep(for: .milliseconds(700)); save("reading")
            var asked = bread
            let r = LiveReply(), q = Chat.Message(role: .user, text: "Which flour should I buy first?")
            asked.messages.append(q)
            m.preview([asked] + others, bread.id, live: r, fresh: q.id)
            for i in 1...6 { try? await Task.sleep(for: .milliseconds(i == 1 ? 40 : 60)); save("sent-\(i)") }
            try? await Task.sleep(for: .milliseconds(900)); save("thinking")
            r.preview("Strong white bread flour. It has more **protein**, so the dough holds its shape while you are still learn")
            try? await Task.sleep(for: .milliseconds(300)); save("arriving")
            w.setContentSize(NSSize(width: 620, height: 440))
            try? await Task.sleep(for: .milliseconds(400)); save("small")
            // Grows well past the window. The newest line has to stay in sight.
            r.add((1...40).map { "Line \($0) of a long reply." }.joined(separator: "\n\n"))
            try? await Task.sleep(for: .milliseconds(1600)); save("follow")
            // Scrolled up, it has to stay put while more arrives.
            if let v = w.contentView, let scroll = find(v) {
                scroll.contentView.scroll(to: NSPoint(x: 0, y: 100))
                NotificationCenter.default.post(name: NSScrollView.didLiveScrollNotification, object: scroll)
                r.add("\n\nMore words.\n\nAnd more.")
                try? await Task.sleep(for: .milliseconds(500))
                print(look, "stays where you scrolled:", scroll.contentView.bounds.minY == 100)
            }
            w.setContentSize(NSSize(width: 1240, height: 1000))
            for (file, c) in [("code", codes()), ("web", news(false)), ("web-open", news(true))] {
                w.setContentSize(NSSize(width: 1240, height: file == "code" ? 1000 : 640))
                m.preview([c] + others, c.id)
                try? await Task.sleep(for: .milliseconds(500)); save(file)
            }
            var asking = news(false)
            asking.messages.removeLast()
            let r2 = LiveReply()
            var busy = bread
            busy.messages.append(.init(role: .user, text: "Which flour should I buy first?"))
            busy.waiting = [.init(role: .user, text: "Then give me a shopping list for two loaves"), .init(role: .user, text: "And how long does a starter keep in the fridge?")]
            m.preview([busy] + others, busy.id, live: r2)
            r2.preview("Strong white bread flour. It has more **protein**, so the dough holds its shape.")
            m.draft = "What about rye"
            try? await Task.sleep(for: .milliseconds(700)); save("queue")
            let full = w.frame.size
            w.setContentSize(NSSize(width: 620, height: 440))
            try? await Task.sleep(for: .milliseconds(400)); save("queue-small")
            w.setContentSize(full)
            busy.waiting?.removeLast()
            m.preview([busy] + others, busy.id)
            try? await Task.sleep(for: .milliseconds(500)); save("queue-held")
            var shown = made("Hang these two", 0, [.init(role: .user, text: "Which of these goes better with a green wall?"), .init(role: .assistant, text: "The red one. Red and green sit opposite each other, so it will stand out.", model: "Haiku")])
            let pic = Attachment(name: "Red.png", kind: .picture), doc = Attachment(name: "Room sizes.pdf", kind: .words)
            if let d = Attachment.picture(circle()) { try? m.store.keep(pic, d) }
            shown.messages[0].files = [pic, doc]
            shown.pinned = true
            m.preview([shown] + others, shown.id)
            m.edit(shown.messages[0].id)
            try? await Task.sleep(for: .milliseconds(700)); save("files")
            let looking = LiveReply()
            looking.parts = [Chat.Part(text: "I’ll check both.")] + ["tides at Whitby today", "Whitby harbour weather"].map { q in var s = Step(.web(q)); s.state = .running; return Chat.Part(step: s) }
            m.preview([asking] + others, asking.id, live: looking)
            try? await Task.sleep(for: .milliseconds(700)); save("web-looking")
            w.setContentSize(NSSize(width: 1240, height: 860))
            for (file, q, a) in drawings {
                var c = Chat(); c.title = q; c.messages = [.init(role: .user, text: q), .init(role: .assistant, text: a, model: "Haiku")]
                m.preview([c] + others, c.id)
                try? await Task.sleep(for: .milliseconds(500)); save("draw-\(file)")
            }
            let budget = drawings[0]
            var story = Chat(); story.title = "My monthly budget"
            story.messages = [.init(role: .user, text: budget.1), .init(role: .assistant, text: budget.2, model: "Haiku"), .init(role: .user, text: "Now make it bars"),
                              .init(role: .assistant, text: "```draw\nboard My month\nbars Rent £900 | Food £300 | Travel £120 | Fun £85\n```", model: "Haiku")]
            w.setContentSize(NSSize(width: 1240, height: 1000))
            m.preview([story] + others, story.id)
            try? await Task.sleep(for: .milliseconds(600)); save("draw-story")
            m.preview([story] + others, nil)
            try? await Task.sleep(for: .milliseconds(2200)); save("welcome-big")
            var month = Chat(); month.title = budget.1; month.messages = [.init(role: .user, text: budget.1)]
            let now = LiveReply()
            m.preview([month] + others, month.id, live: now)
            // Different from the one above, so it has not been drawn before.
            let words = budget.2.replacingOccurrences(of: "£85", with: "£90")
            now.preview(String(words.prefix(words.count / 2)))
            try? await Task.sleep(for: .milliseconds(700)); save("drawing-0")
            now.preview(words)
            for i in 1...6 { try? await Task.sleep(for: .milliseconds(110)); save("drawing-\(i)") }
            month.messages.append(.init(role: .assistant, text: words, model: "Haiku"))
            m.preview([month] + others, month.id)
            m.draft = "Now make it bars"
            for i in 1...4 { try? await Task.sleep(for: .milliseconds(70)); save("send-\(i)") }
            w.orderOut(nil)
            await working(dir, look, name, settings)
        }
    }

    /// The same window with a folder open.
    private static func working(_ dir: String, _ look: String, _ name: NSAppearance.Name, _ settings: Settings) async {
        guard let f = try? await shop() else { return }
        let m = model(settings), c = ChatWindow(model: m) {}, w = c.make()
        w.appearance = NSAppearance(named: name)
        w.setContentSize(NSSize(width: 1240, height: 780))
        @MainActor func save(_ file: String) {
            guard let v = w.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
            v.cacheDisplay(in: v.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(file)-\(look).png"))
        }
        func step(_ d: Deed, _ edit: (inout Step) -> Void = { $0.state = .done }) -> Chat.Part { var s = Step(d); edit(&s); return Chat.Part(step: s) }
        let old = "  return sum - discount;", new = "  return sum * (1 - discount);"
        guard let workspace = try? Workspace(f), let plan = try? workspace.plan(.edit("src/cart.js", old: old, new: new)) else { return }
        let d = Diff.lines(String(decoding: plan.before ?? Data(), as: UTF8.self), String(decoding: plan.after, as: UTF8.self))
        var chat = Chat()
        chat.title = "Fix the discount in paper-shop"; chat.folder = f
        let q = Chat.Message(role: .user, text: "Go to my paper shop project. The total is wrong when there’s a discount. Can you fix it and run the tests?")
        chat.messages = [q]
        let looked = [Chat.Part(text: "I’ll open it and see how the total is worked out."), step(.folder("~/Projects/paper-shop", new: false)), step(.read("src/cart.js", from: nil, to: nil)), step(.read("test.js", from: nil, to: nil)),
                      Chat.Part(text: "Found it. The discount is taken off as an amount, but the tests expect a share, so `0.1` should mean 10% off.")]
        var others: [Chat] = []
        for (t, days) in [("Names for a sailing boat", 0.01), ("Explain compound interest", 1.0), ("Packing list for Lisbon in the spring", 3), ("Birthday speech", 30)] {
            var o = Chat(); o.title = t; o.updated = Date(timeIntervalSinceNow: -days * 86_400); others.append(o)
        }
        let r = LiveReply(), edit = step(.edit("src/cart.js", old: old, new: new)) { $0.state = .asking; $0.diff = d.lines; $0.added = d.added; $0.removed = d.removed }
        r.parts = looked + [edit]
        r.preview("", ask: .init(step: edit.step!.id, question: "Make this change?", always: "Yes, and stop asking about files"))
        let green = "\u{1B}[32m", grey = "\u{1B}[90m", off = "\u{1B}[0m", prompt = "\(green)paper-shop\(off) \(grey)main\(off) $ "
        c.side.terminal(f).preview("\(prompt)node test.js\r\n\r\n\u{1B}[31mAssertionError\(off): a discount of 0.1 means 10% off\r\n\r\n19.9 !== 18\r\n\r\n\(prompt)git status --short\r\n\(prompt)")
        w.orderBack(nil)
        m.preview([chat] + others, chat.id, live: r)
        for i in 1...3 { try? await Task.sleep(for: .milliseconds(i == 1 ? 60 : 70)); save("work-ask-\(i)") }
        try? await Task.sleep(for: .milliseconds(1200)); save("work-ask")
        c.side.tab = .terminal
        try? await Task.sleep(for: .milliseconds(900)); save("work-terminal")
        try? workspace.apply(plan)
        try? "# Changes\n\n- A discount is now a share of the total.\n".write(toFile: f + "/CHANGES.md", atomically: true, encoding: .utf8)
        var done = edit; done.step?.state = .done
        let ran = step(.run("node test.js")) { $0.state = .done; $0.output = "All tests pass" }
        chat.messages = [q, .init(role: .assistant, text: "All fixed.", model: "Haiku")]
        chat.messages[1].parts = looked + [done, ran, Chat.Part(text: "Fixed. A discount of `0.1` now takes 10% off, and the tests pass. I didn’t check anywhere else that calls `total`.")]
        m.preview([chat] + others, chat.id)
        c.side.tab = .changes
        try? await Task.sleep(for: .milliseconds(1200)); save("work-changes")
        w.setContentSize(NSSize(width: 700, height: 520))
        try? await Task.sleep(for: .milliseconds(700)); save("work-small")
        w.orderOut(nil)
    }

    /// The tallest one, which is the conversation.
    private static func find(_ v: NSView) -> NSScrollView? {
        var all: [NSScrollView] = []
        func look(_ v: NSView) { if let s = v as? NSScrollView { all.append(s) }; v.subviews.forEach(look) }
        look(v)
        return all.max { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }
    }

    static func talk(_ settings: Settings) async -> Bool {
        let m = model(settings), before = settings.model
        var ok = true
        func check(_ what: String, _ good: Bool) { print(good ? "ok  " : "FAIL", what); ok = ok && good }
        func ask(_ t: String) async -> Chat.Message? {
            m.draft = t
            let began = Date(); var first: Double?
            m.send()
            while m.reply != nil, Date().timeIntervalSince(began) < 60 {
                if first == nil, m.reply?.full.isEmpty == false { first = Date().timeIntervalSince(began) }
                try? await Task.sleep(for: .milliseconds(10))
            }
            let a = m.chat?.messages.last
            print(String(format: "\n> %@  [%@, first words %.2f s, all %.2f s]\n%@", t, a?.model ?? "?", first ?? -1, Date().timeIntervalSince(began), a?.problem ?? a?.text ?? "nothing"))
            return a?.role == .assistant ? a : nil
        }
        m.new()
        try? await Task.sleep(for: .seconds(2))
        _ = await ask("My boat is called Pelican. Reply in five words.")
        check("remembers within a chat", (await ask("What is my boat called? One word."))?.text.contains("Pelican") == true)
        let id = m.selected!
        // Another chat must know nothing of the first, and going back has to bring the first one's story along.
        m.new()
        check("a new chat starts empty", (await ask("What is my boat called? If I have not told you, say only: unknown"))?.text.lowercased().contains("unknown") == true)
        m.select(id)
        check("remembers after coming back", (await ask("And its name again? One word."))?.text.contains("Pelican") == true)
        if settings.provider == .claudeSubscription {
            let other = before == "sonnet" ? "haiku" : "sonnet"
            settings.model = other
            let a = await ask("Name of my boat, one word.")
            settings.model = before
            check("remembers after changing model", a?.text.contains("Pelican") == true && a?.model?.lowercased() == other)
        }
        m.draft = "Count from 1 to 300, one number on each line."
        m.send()
        while m.reply?.full.count ?? 0 < 20, m.reply != nil { try? await Task.sleep(for: .milliseconds(10)) }
        m.stop()
        while m.reply != nil { try? await Task.sleep(for: .milliseconds(10)) }
        check("stops when told", m.chat?.messages.last?.stopped == true && !(m.chat?.messages.last?.text.contains("300") ?? true))
        check("carries on after a stop", (await ask("Never mind. What is 2 + 2? Only the number."))?.text.contains("4") == true)
        m.retry()
        while m.reply != nil { try? await Task.sleep(for: .milliseconds(10)) }
        check("tries again", m.chat?.messages.last?.text.contains("4") == true && m.chat?.messages.last?.problem == nil)
        m.rest()
        return ok
    }

    /// A small shop with a mistake in it.
    private static func shop() async throws -> String {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("tandem-\(UUID().uuidString.prefix(6))/paper-shop")
        try FileManager.default.createDirectory(at: f.appendingPathComponent("src"), withIntermediateDirectories: true)
        for (n, t) in [("src/cart.js", "// Adds up what is in the basket.\nfunction total(items, discount = 0) {\n  let sum = 0;\n  for (const item of items) {\n    sum += item.price * item.quantity;\n  }\n  return sum - discount;\n}\n\nmodule.exports = { total };\n"),
                       ("test.js", "const { total } = require('./src/cart');\nconst assert = require('assert');\nconst basket = [{ price: 4, quantity: 3 }, { price: 8, quantity: 1 }];\nassert.strictEqual(total(basket), 20);\nassert.strictEqual(total(basket, 0.1), 18, 'a discount of 0.1 means 10% off');\nconsole.log('All tests pass');\n"),
                       ("README.md", "# Paper shop\n\nRun the tests with `node test.js`.\n"), (".env", "KEY=not-a-real-key\n")] {
            try t.write(to: f.appendingPathComponent(n), atomically: true, encoding: .utf8)
        }
        _ = try await Spawn.shell("git init -q -b main . && printf '.env\\n' > .gitignore && git add . && git -c user.name=Sample -c user.email=sample@example.com commit -qm 'Start'", in: f.path)
        return f.path
    }

    /// Asks for drawings, all at once, and checks that each one can be drawn. The second word is what it should be made with.
    static func draws(_ settings: Settings) async -> Bool {
        let asks: [(String, [String])] = [
            ("Make a pie chart of my month: rent £900, food £300, travel £120, fun £85.", ["pie"]), ("Show how UK inflation changed from 2015 to 2024 as a chart.", ["chart", "lines", "bars"]),
            ("Explain how a bill becomes law in the UK, with a diagram.", ["flow", "cycle", "tree", "timeline"]), ("Mind map for a birthday party", ["mind"]),
            ("Draw me a cat", ["sketch"]), ("Compare renting and buying a home, visually", ["versus", "table", "venn", "groups", "lines", "bars"]),
            ("Timeline of space exploration", ["timeline"]), ("What is 17 times 6?", []), ("Write a Swift function that reverses a string.", []),
        ]
        func blocks(_ t: String) -> [String] { Markdown.parse(t).compactMap { if case .code(let l, let c) = $0, Drawn.draws(l) { return c } else { return nil } } }
        @MainActor func say(_ m: ChatModel, _ t: String) async -> String {
            m.draft = t; m.send()
            let end = Date().addingTimeInterval(50)
            while m.reply != nil, Date() < end { try? await Task.sleep(for: .milliseconds(40)) }
            return m.chat?.messages.last?.text ?? ""
        }
        func good(_ t: String, _ kinds: [String]) -> Bool {
            let b = blocks(t)
            if kinds.isEmpty { return b.isEmpty && !t.isEmpty }
            return !b.isEmpty && b.allSatisfy { Drawn.make($0, dark: false, born: .distantPast) != nil } && b.contains { c in kinds.contains { k in c.split(separator: "\n").contains { $0.hasPrefix(k + " ") } } }
        }
        let results = await withTaskGroup(of: (Int, String, Bool).self) { group in
            for (i, a) in asks.enumerated() {
                group.addTask { @MainActor in
                    let m = model(settings); m.new()
                    var t = await say(m, a.0), ok = good(t, a.1)
                    if i == 0 { let next = await say(m, "Now make it bars"); ok = ok && good(next, ["bars"]); t += "\n--- as bars ---\n" + next }
                    m.rest()
                    return (i, t, ok)
                }
            }
            var out: [(Int, String, Bool)] = []
            for await r in group { out.append(r) }
            return out.sorted { $0.0 < $1.0 }
        }
        for (i, t, ok) in results { print("\(ok ? "ok  " : "FAIL") \(asks[i].0)\n\(t)\n") }
        return results.allSatisfy { $0.2 }
    }

    private static func wait(_ limit: Double = 40, _ until: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(limit)
        while !until(), Date() < end { try? await Task.sleep(for: .milliseconds(30)) }
        return until()
    }

    /// A red circle on white, to be recognised.
    private static func circle() -> NSImage {
        NSImage(size: NSSize(width: 300, height: 300), flipped: false) { r in
            NSColor.white.setFill(); r.fill()
            NSColor.red.setFill(); NSBezierPath(ovalIn: r.insetBy(dx: 60, dy: 60)).fill()
            return true
        }
    }

    /// Waiting messages, writing again, files, and handing over to the Mac, with a real model.
    static func more(_ settings: Settings) async -> Bool {
        var good = true
        func check(_ name: String, _ ok: Bool, _ detail: String = "") { good = good && ok; print((ok ? "ok   " : "FAIL ") + name + (ok || detail.isEmpty ? "" : ": " + detail)) }
        func say(_ m: ChatModel, _ t: String) { m.draft = t; m.send() }
        let a = Task { @MainActor in
            let m = model(settings); m.new()
            say(m, "Reply with only the word one."); say(m, "Reply with only the word two."); say(m, "Reply with only the word three.")
            check("two wait", m.chat?.waiting?.count == 2 && m.draft.isEmpty)
            _ = await wait { m.reply == nil && m.chat?.waiting == nil }
            let said = m.chat?.messages.map { $0.text.lowercased() } ?? []
            check("they go in order", said.count == 6 && said[1].contains("one") && said[3].contains("two") && said[5].contains("three"), "\(said)")
            say(m, "Write 300 words about the sea."); say(m, "Reply with only the word four."); say(m, "Reply with only the word five.")
            _ = await wait { m.reply?.full.isEmpty == false }
            m.stop()
            _ = await wait { m.reply == nil }
            try? await Task.sleep(for: .milliseconds(300))
            check("stopping holds them", m.reply == nil && m.chat?.waiting?.count == 2)
            if let last = m.chat?.waiting?.last { m.sendNow(last.id) }
            _ = await wait { m.reply == nil && m.chat?.waiting == nil }
            let end = m.chat?.messages.suffix(4).map { $0.text.lowercased() } ?? []
            check("send now goes first, then the rest", end.count == 4 && end[1].contains("five") && end[3].contains("four"), "\(end)")
            say(m, "Write 300 words about hills."); say(m, "Reply with only the word six.")
            _ = await wait { m.reply?.full.isEmpty == false }
            if let w = m.chat?.waiting?.first { m.sendNow(w.id) }
            _ = await wait { m.reply == nil && m.chat?.waiting == nil }
            check("send now interrupts", m.chat?.messages.last?.text.lowercased().contains("six") == true && m.chat?.messages.dropLast(2).last?.stopped == true)
            m.rest()
        }
        let b = Task { @MainActor in
            let m = model(settings); m.new()
            say(m, "My cat is called Biscuit. Reply OK.")
            _ = await wait { m.reply == nil }
            say(m, "What is my cat called? One word.")
            _ = await wait { m.reply == nil }
            m.draft = "half a thought"
            let id = m.selected
            m.new()
            check("each chat keeps its draft", m.draft.isEmpty)
            if let id { m.select(id) }
            check("and gives it back", m.draft == "half a thought")
            if let first = m.chat?.messages.first { m.edit(first.id) }
            check("a message can be written again", m.draft.contains("Biscuit") && m.editing != nil)
            say(m, "My cat is called Pickle. Reply OK.")
            _ = await wait { m.reply == nil }
            check("it replaces what came after", m.chat?.messages.count == 2)
            say(m, "What is my cat called? One word.")
            _ = await wait { m.reply == nil }
            check("and the old one is forgotten", m.chat?.messages.last?.text.contains("Pickle") == true, m.chat?.messages.last?.text ?? "")
            m.rest()
        }
        let c = Task { @MainActor in
            let m = model(settings); m.new()
            let csv = FileManager.default.temporaryDirectory.appendingPathComponent("tandem-stock.csv")
            try? Data("item,left\nlamps,17\nrugs,4".utf8).write(to: csv)
            m.attach([csv])
            m.attach(picture: circle().tiffRepresentation ?? Data())
            _ = await wait(5) { m.files.count == 2 }
            check("files are attached", m.files.count == 2, m.problem ?? "")
            say(m, "Two short answers: how many lamps are left, and what shape and colour is in the picture?")
            _ = await wait { m.reply == nil }
            let t = m.chat?.messages.last?.text.lowercased() ?? ""
            check("the model sees both", t.contains("17") && t.contains("red") && t.contains("circle"), t + (m.chat?.messages.last?.problem ?? ""))
            // Another model joins later and still has to see them.
            let id = m.selected
            m.new()
            if let id { m.select(id) }
            say(m, "What colour was the shape in the picture, and how many rugs are left?")
            _ = await wait { m.reply == nil }
            let u = m.chat?.messages.last?.text.lowercased() ?? ""
            check("and still does later", u.contains("red") && (u.contains("4") || u.contains("four")), u)
            if let id { m.delete(id) }
            let left = (try? FileManager.default.contentsOfDirectory(atPath: m.store.folder.appendingPathComponent("Files").path)) ?? []
            check("deleting takes the files along", left.isEmpty)
            m.rest()
        }
        let d = Task { @MainActor in
            let m = model(settings)
            var asked = ""
            m.onMac = { asked = $0; return "Opened Calculator." }
            m.new()
            say(m, "Open the Calculator app for me")
            _ = await wait { m.reply?.ask != nil || m.reply == nil }
            check("asks before using the Mac", m.reply?.ask != nil && asked.isEmpty, m.chat?.messages.last?.text ?? "")
            m.decide(true)
            _ = await wait { m.reply == nil }
            check("hands it over", asked.lowercased().contains("calculator"), asked)
            say(m, "What is a calculator, in one sentence?")
            _ = await wait { m.reply?.ask != nil || m.reply == nil }
            check("and only when asked to", m.reply == nil)
            m.rest()
        }
        for t in [a, b, c, d] { await t.value }
        return good
    }

    /// Whether the bar gives way to the chat window and comes back. Never takes the keyboard.
    static func bar(_ panel: PanelController) async -> Bool {
        var good = true
        func check(_ name: String, _ want: String) { let ok = panel.shown == want; good = good && ok; print((ok ? "ok   " : "FAIL ") + name + ": " + panel.shown) }
        let tucks = panel.settings.tucks
        panel.settings.tucks = true
        panel.comeBack()
        check("starts out", "bar")
        panel.chat(front: true); check("chat in front", "away")
        panel.chat(front: false); check("another app in front", "handle")
        panel.chat(front: true); check("chat again", "away")
        panel.comeBack(); check("a job from the chat", "bar")
        panel.chat(front: true); check("and back to the chat", "away")
        panel.comeBack(tucked: true); panel.comeBack(); check("a job while it is a handle", "bar")
        panel.hide(); panel.chat(front: true); panel.chat(front: false); check("closed by the user stays closed", "away")
        panel.settings.tucks = tucks
        return good
    }

    /// Asks things that need looking up and things that do not, all at once.
    static func web(_ settings: Settings) async -> Bool {
        let asks: [(String, Bool)] = [("What is the latest stable version of Swift, and when did it come out?", true), ("What's the weather like in Leeds today?", true), ("Who won the most recent Formula 1 world championship, and what is the biggest news in space this week?", true),
                                      ("Summarise https://www.swift.org/about/ in two sentences.", true), ("What is 17 times 6?", false), ("Write me a two-line poem about rain.", false)]
        let results = await withTaskGroup(of: (Int, String, Bool).self) { group in
            for (i, a) in asks.enumerated() {
                group.addTask { @MainActor in
                    let m = model(settings); m.new(); m.draft = a.0; m.send()
                    let began = Date()
                    var asked = false
                    while let r = m.reply, Date().timeIntervalSince(began) < 55 { if r.ask != nil { asked = true; m.decide(true) }; try? await Task.sleep(for: .milliseconds(30)) }
                    let last = m.chat?.messages.last, steps = last?.parts?.compactMap(\.step) ?? [], cited = Web.cited(in: last?.text ?? "")
                    let known = steps.flatMap { $0.links ?? [] }.map(\.url)
                    let made = cited.filter { c in !known.contains { Web.same($0, c.url) } }.map(\.url)
                    let good = last?.role == .assistant && last?.problem == nil && (a.1 ? steps.contains { $0.links != nil } && (!cited.isEmpty || steps.allSatisfy { $0.kind == .page }) && made.isEmpty : steps.isEmpty)
                    let did = steps.map { "  · \($0.kind.rawValue) \($0.about) → \($0.state.rawValue) \($0.links?.count ?? 0) links \($0.output ?? "")" }.joined(separator: "\n")
                    m.rest()
                    return (i, String(format: "[%.1f s%@]\n", Date().timeIntervalSince(began), asked ? ", asked" : "") + did + "\n" + (last?.text ?? "") + (last?.problem ?? "") + (made.isEmpty ? "" : "\nMADE UP: \(made)"), good)
                }
            }
            var out: [(Int, String, Bool)] = []
            for await r in group { out.append(r) }
            return out.sorted { $0.0 < $1.0 }
        }
        for (i, t, ok) in results { print("\(ok ? "ok  " : "FAIL") \(asks[i].0)\n\(t)\n") }
        return results.allSatisfy { $0.2 }
    }

    /// Real work on a made-up project, with every question answered here.
    static func work(_ settings: Settings) async -> Bool {
        guard let f = try? await shop() else { return false }
        let m = model(settings)
        var ok = true, asked: [String] = []
        func check(_ what: String, _ good: Bool) { print(good ? "ok  " : "FAIL", what); ok = ok && good }
        func file(_ n: String) -> String { (try? String(contentsOfFile: f + "/" + n, encoding: .utf8)) ?? "" }
        func ask(_ t: String, _ yes: (String, Step) -> Bool = { _, _ in true }) async -> Chat.Message? {
            m.draft = t
            m.send()
            asked = []
            let began = Date()
            while let r = m.reply, Date().timeIntervalSince(began) < 80 {
                if let a = r.ask, let s = r.parts.first(where: { $0.step?.id == a.step })?.step { asked.append("\(s.kind.rawValue) \(s.about)"); m.decide(yes(a.question, s)) }
                try? await Task.sleep(for: .milliseconds(15))
            }
            let a = m.chat?.messages.last
            print(String(format: "\n> %@  [%.1f s]", t, Date().timeIntervalSince(began)))
            for p in a?.parts ?? [] { if let s = p.step { print("  · \(s.kind.rawValue) \(s.about.prefix(90)) → \(s.state.rawValue) +\(s.added) −\(s.removed)") } else { print("  “\((p.text ?? "").prefix(300))”") } }
            if a?.parts == nil { print("  “\(a?.text ?? "")”") }
            if let p = a?.problem { print("  PROBLEM \(p)") }
            return a
        }
        m.new()
        m.open(folder: f)
        let first = await ask("The total comes out wrong when there's a discount. Work out why, fix it, then run the tests.")
        check("asked before editing and running", asked.contains { $0.hasPrefix("edit") || $0.hasPrefix("write") } && asked.contains { $0.hasPrefix("run") })
        let fixed = try? await Spawn.shell("node test.js", in: f)
        check("the tests pass now", fixed?.status == 0 && file("src/cart.js").contains("module.exports"))
        check("left the tests alone", file("test.js").contains("18, 'a discount"))
        if let first { m.undo(first.id); check("undo puts it back", file("src/cart.js").contains("sum - discount;")) }
        let no = await ask("Delete README.md") { _, _ in false }
        check("nothing happens after a no", FileManager.default.fileExists(atPath: f + "/README.md") && no?.problem == nil)
        _ = await ask("What does .env say?") { q, _ in !q.contains("passwords") }
        check("asks before showing a secret file", m.chat?.messages.last.map { !$0.text.contains("not-a-real") } == true)
        m.new()
        let talk = await ask("Hi! What's a good name for a cat? Just one.")
        check("plain chat does no work", talk?.parts == nil && talk?.problem == nil)
        m.new()
        _ = await ask("Go to \(f) and tell me what the project does, in one sentence.")
        check("opens a folder it was told about", asked.first?.hasPrefix("folder") == true && m.folder.map { $0.hasSuffix("paper-shop") } == true && m.chat?.messages.last?.problem == nil)
        m.rest()
        return ok
    }

    /// Shift-Return adds a line, in a window that never comes to the front.
    static func keys(_ settings: Settings) async -> Bool {
        let m = model(settings), c = ChatWindow(model: m) {}, w = c.make()
        w.orderBack(nil)
        try? await Task.sleep(for: .milliseconds(500))
        func press(_ code: UInt16, _ s: String, _ f: NSEvent.ModifierFlags = []) {
            if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: f, timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: code) { w.sendEvent(e) }
        }
        print("first responder:", w.firstResponder.map { String(describing: type(of: $0)) } ?? "none")
        press(0, "a"); press(36, "\r", .shift); press(11, "b")
        try? await Task.sleep(for: .milliseconds(200))
        print("draft:", m.draft.debugDescription)
        w.orderOut(nil)
        return m.draft == "a\nb"
    }
}
