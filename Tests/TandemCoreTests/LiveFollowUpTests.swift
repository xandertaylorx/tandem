import XCTest
@testable import TandemCore

/// Conversations that went wrong once, asked of a real model. Off unless TANDEM_LIVE names a provider.
final class LiveFollowUpTests: XCTestCase {
    func testFollowUps() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let kind = env["TANDEM_LIVE"].flatMap(ProviderKind.init) else { throw XCTSkip("set TANDEM_LIVE to run") }
        func map(_ window: String, _ elements: [ScreenElement] = []) -> String {
            ScreenMap(app: "Google Chrome", window: window, display: CGRect(x: 0, y: 0, width: 1440, height: 810), size: CGSize(width: 1440, height: 810), elements: elements).describe()
        }
        func board(_ title: String) -> String {
            "\nON SHOW: your board “\(title)”. Written now without a board line: flow, cycle, tree, chart, bars or cells replaces what is on it, card replaces its notes, and shapes are added to it in the same coordinates. Do not clear first."
        }
        func has(_ c: [Command], _ test: (Command) -> Bool) -> Bool { c.contains(where: test) }
        func chart(_ c: [Command]) -> Bool { has(c) { if case .chart(let p, _) = $0 { return p.count > 3 }; return false } }
        func grid(_ c: [Command], _ test: ([[String]]) -> Bool) -> Bool { has(c) { if case .cells(let r) = $0 { return test(r) }; return false } }
        func boxes(_ c: [Command]) -> Bool {
            c.filter { if case .drag = $0 { return true }; return false }.count > 1 && c.filter { if case .type = $0 { return true }; return false }.count > 1 && !has(c, \.floats)
        }
        typealias Turns = [(say: String, window: String, ok: ([Command]) -> Bool)]
        let page = "Bread - Wikipedia", white = "Excalidraw Whiteboard"
        let cases: [(String, Turns)] = [
            ("game", [("Let's play noughts and crosses, you just sketch it.", page, { grid($0) { $0.count == 3 && $0.allSatisfy { $0.count == 3 } } }),
                      ("Top left." + board("Noughts and crosses"), page, { c in grid(c) { $0.count == 3 && !$0[0][0].isEmpty && $0.joined().filter { !$0.isEmpty }.count == 2 } }),
                      ("Bottom, right?" + board("Noughts and crosses"), page, { c in grid(c) { $0.count == 3 && !$0[2][2].isEmpty && $0.joined().filter { !$0.isEmpty }.count == 4 } })]),
            ("pound", [("Sketch about the Great British pound compared to the US dollar since 2001.", page, chart),
                       ("Add actual figures." + board("GBP vs USD since 2001"), page, { c in chart(c) || has(c) { if case .card = $0 { return true }; if case .done = $0 { return true }; return false } })]),
            ("costs", [("draw me a graph of rent 900, food 300, travel 140 and fun 85", page, chart)]),
            ("white", [("draw on here, like make a whiteboard about how AI models are made\n" + Whiteboard.note, white, boxes)]),
            ("hello", [("Hello?", page, { c in c.filter { switch $0 { case .say, .ask, .done(_): return true; default: return false } }.count == 1 })]),
        ]
        let results = try await withThrowingTaskGroup(of: [Bool].self) { group in
            for (name, turns) in cases {
                group.addTask {
                    let p = ProviderConfig(kind: kind, model: env["TANDEM_MODEL"] ?? "", key: env["TANDEM_KEY"] ?? "").make()
                    try await p.begin(system: Prompt.system(instructions: "", memory: [], guide: false))
                    var out: [Bool] = []
                    for t in turns {
                        var parser = CommandStream(), commands: [Command] = [], text = ""
                        for try await d in try await p.stream(Turn(text: "USER: \(t.say)\nTEACHING MODE OFF. Follow the user's request.\n\(map(t.window))")) { text += d; commands += parser.feed(d) }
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
