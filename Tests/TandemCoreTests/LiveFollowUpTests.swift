import XCTest
@testable import TandemCore

/// Conversations that went wrong once, asked of a real model. Off unless TANDEM_LIVE names a provider.
final class LiveFollowUpTests: XCTestCase {
    func testFollowUps() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let kind = env["TANDEM_LIVE"].flatMap(ProviderKind.init) else { throw XCTSkip("set TANDEM_LIVE to run") }
        func map(_ window: String, _ elements: [ScreenElement] = []) -> String {
            var m = ScreenMap(app: window == "Desktop" ? "Finder" : window == "Presents" ? "Notes" : "Google Chrome", window: window, display: CGRect(x: 0, y: 0, width: 1440, height: 810), size: CGSize(width: 1440, height: 810), elements: elements)
            m.others = ["Finder", "Google Chrome", "Notes"].filter { $0 != m.app }
            return m.describe()
        }
        func board(_ title: String) -> String {
"\n" + OnShow.board(title)
        }
        func has(_ c: [Command], _ test: (Command) -> Bool) -> Bool { c.contains(where: test) }
        func chart(_ c: [Command]) -> Bool { has(c) { if case .chart(let p, _) = $0 { return p.count > 3 }; return false } }
        func fig(_ kinds: String...) -> ([Command]) -> Bool { { c in has(c) { if case .figure(let f) = $0 { return kinds.contains { f.line.hasPrefix($0 + " ") } }; return false } && !has(c) { if case .area = $0 { return true }; if case .prose = $0 { return true }; return false } } }
        func grid(_ c: [Command], _ test: ([[String]]) -> Bool) -> Bool { has(c) { if case .cells(let r) = $0 { return test(r) }; return false } }
        func boxes(_ c: [Command]) -> Bool {
            c.filter { if case .drag = $0 { return true }; return false }.count > 1 && c.filter { if case .type = $0 { return true }; return false }.count > 1 && !has(c, \.floats)
        }
        func card(_ c: [Command], _ test: ([String]) -> Bool) -> Bool { has(c) { if case .card(_, let l) = $0 { return test(Array(l.dropFirst())) }; return false } }
        typealias Turns = [(say: String, window: String, ok: ([Command]) -> Bool)]
        let page = "Bread - Wikipedia", white = "Excalidraw Whiteboard"
        let cases: [(String, Turns)] = [
            ("game", [("Let's play noughts and crosses, you just sketch it.", page, { grid($0) { $0.count == 3 && $0.allSatisfy { $0.count == 3 } } }),
                      ("Top left." + board("Noughts and crosses"), page, { c in grid(c) { $0.count == 3 && !$0[0][0].isEmpty && $0.joined().filter { !$0.isEmpty }.count == 2 } }),
                      ("Bottom, right?" + board("Noughts and crosses"), page, { c in grid(c) { $0.count == 3 && !$0[2][2].isEmpty && $0.joined().filter { !$0.isEmpty }.count == 4 } })]),
            ("pound", [("Sketch about the Great British pound compared to the US dollar since 2001.", page, chart),
                       ("Add actual figures." + board("GBP vs USD since 2001"), page, { c in chart(c) || has(c) { if case .card = $0 { return true }; if case .done = $0 { return true }; return false } })]),
            ("costs", [("draw me a graph of rent 900, food 300, travel 140 and fun 85", page, chart)]),
            ("pie", [("Plot a pie chart about the US GDP.", page, fig("pie")),
                     ("Now do it as bars." + "\n" + OnShow.board("US GDP by sector", drawn: "pie Services 77% | Industry 18% | Government 4% | Farming 1%"), page, { has($0) { if case .chart(_, true) = $0 { return true }; return false } })]),
            ("lines", [("Show me UK and France population since 1980 on a graph.", page, fig("lines", "groups"))]),
            ("time", [("Draw a timeline of the space race.", page, fig("timeline"))]),
            ("versus", [("Compare renting and buying a house, on the screen.", page, fig("versus", "table"))]),
            ("mind", [("Make a mind map for planning a birthday party.", page, fig("mind"))]),
            ("venn", [("Sketch a Venn diagram of cats and dogs.", page, fig("venn"))]),
            ("table", [("Put a table on screen of the four biggest planets with their size and number of moons.", page, fig("table"))]),
            ("white", [("draw on here, like make a whiteboard about how AI models are made\n" + Whiteboard.note, white, boxes)]),
            ("list", [("Sketch a Christmas list on screen with Ann: chocolate, and Bob: a scarf. Then I'll say some things and you can add to it.", page, { c in card(c) { $0.count >= 2 } && !has(c) { if case .flow = $0 { return true }; return false } }),
                      ("Let's add a film poster for Bob." + "\n" + OnShow.list("Christmas list", ["Ann: chocolate", "Bob: a scarf"], place: "right"), "Presents",
                       { c in card(c) { $0.count == 2 && $0.contains { $0.contains("carf") && $0.lowercased().contains("poster") } } && !c.contains(where: \.controlsMac) }),
                      ("Let's do a card for everyone too." + "\n" + OnShow.list("Christmas list", ["Ann: chocolate", "Bob: a scarf, a film poster"], place: "right"), "Presents",
                       { c in card(c) { $0.count == 2 && $0.allSatisfy { $0.lowercased().contains("card") } } && !c.contains(where: \.controlsMac) })]),
            ("tabs", [("What tabs do I have open?", "Desktop", { has($0) { if case .open(let n) = $0 { return n.contains("Chrome") }; return false } })]),
            ("teach", [("Turn on Dark Mode.", page, { c in !c.contains(where: \.controlsMac) && has(c) { if case .watch = $0 { return true }; return false } }),
                       ("Go on.\nThe user has not done it yet. Reply only with watch 600, and do not say or draw it again.", page, { c in c.count == 1 })]),
            ("hello", [("Hello?", page, { c in 
                // The app leaves out a question that repeats the one before it.
                if c.count == 2, case .say(let s) = c[0], s.hasSuffix("?") { return true }
                return c.filter { switch $0 { case .say, .ask, .done(_): return true; default: return false } }.count == 1  })]),
        ]
        let results = try await withThrowingTaskGroup(of: [Bool].self) { group in
            for (name, turns) in cases {
                group.addTask {
                    let p = ProviderConfig(kind: kind, model: env["TANDEM_MODEL"] ?? "", key: env["TANDEM_KEY"] ?? "").make()
                    try await p.begin(system: Prompt.system(instructions: "", memory: [], guide: false))
                    var out: [Bool] = []
                    for t in turns {
                        var parser = CommandStream(), commands: [Command] = [], text = ""
                        for try await d in try await p.stream(Turn(text: "USER: \(t.say)\n\(name == "teach" ? Prompt.teaching : "TEACHING MODE OFF. Follow the user's request.")\n\(map(t.window))")) { text += d; commands += parser.feed(d) }
                        commands += parser.finish()
                        out.append(t.ok(commands))
                        print("\(out.last! ? "ok  " : "MISS") \(name): \(t.say.prefix(60).replacingOccurrences(of: "\n", with: " "))\n\(text)\n---")
                    }
                    await p.shutdown()
                    return out
                }
            }
            var all: [Bool] = []
            for try await r in group { all += r }
            return all
        }
        XCTAssertGreaterThanOrEqual(results.filter { $0 }.count, results.count - 1)
    }
}
