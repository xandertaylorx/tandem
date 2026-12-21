import XCTest
@testable import TandemCore

/// Talks to a real model. Off unless TANDEM_LIVE names a provider, for example:
///   TANDEM_LIVE=ollama TANDEM_MODEL=qwen3:4b-instruct swift test --filter LiveTests
final class LiveTests: XCTestCase {
    func testFollowsTheCommandFormat() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let kind = env["TANDEM_LIVE"].flatMap(ProviderKind.init) else { throw XCTSkip("set TANDEM_LIVE to run") }
        let p = ProviderConfig(kind: kind, model: env["TANDEM_MODEL"] ?? "", key: env["TANDEM_KEY"] ?? "").make()
        let names = ["Back", "Forward", "Search", "Wi-Fi", "Bluetooth", "Network", "Dark Mode", "Export", "Share", "Done"]
        let map = ScreenMap(app: "Demo", window: "Demo", display: CGRect(x: 0, y: 0, width: 1280, height: 720),
                            size: CGSize(width: 1280, height: 720), elements: names.enumerated().map {
            ScreenElement(id: $0 + 1, role: $1 == "Search" ? "field" : "button", label: $1, frame: CGRect(x: 100, y: 50 * $0 + 40, width: 90, height: 24))
        }, menus: ["File", "Edit", "View"])
        let cases: [(String, (Command) -> Bool)] = [
            ("click Bluetooth", { $0 == .click(.element(5), .single) }),
            ("circle the Export button on my screen", { if case .mark(.circle, .element(8), _) = $0 { return true }; return false }),
            ("search for printers", { if case .fill(.element(3), let s) = $0 { return s.lowercased().contains("printers") }; return false }),
            ("turn on dark mode", { $0 == .click(.element(7), .single) }),
            ("open the Calculator app", { if case .open(let s) = $0 { return s.lowercased().contains("calculator") }; return false }),
        ]
        try await p.begin(system: Prompt.system(instructions: "", memory: [], guide: false))
        var passed = 0
        for (request, expected) in cases {
            let start = CFAbsoluteTimeGetCurrent()
            var parser = CommandStream(), commands: [Command] = [], first = 0.0
            for try await d in try await p.stream(Turn(text: "USER: \(request)\n\(map.describe())")) {
                commands += parser.feed(d)
                if first == 0, !commands.isEmpty { first = CFAbsoluteTimeGetCurrent() - start }
            }
            commands += parser.finish()
            let total = CFAbsoluteTimeGetCurrent() - start
            let ok = commands.contains(where: expected)
            passed += ok ? 1 : 0
            print("\(ok ? "ok  " : "MISS") first command \(Int((first == 0 ? total : first) * 1000)) ms, total \(Int(total * 1000)) ms | \(request) -> \(commands)")
        }
        await p.shutdown()
        XCTAssertGreaterThanOrEqual(passed, 4)
    }

    /// Real misrecognitions, with the screen that gives away what was meant.
    func testUnderstandsMisheardSpeech() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let kind = env["TANDEM_LIVE"].flatMap(ProviderKind.init) else { throw XCTSkip("set TANDEM_LIVE to run") }
        let p = ProviderConfig(kind: kind, model: env["TANDEM_MODEL"] ?? "", key: env["TANDEM_KEY"] ?? "").make()
        func screen(_ app: String, _ items: [(String, String)]) -> ScreenMap {
            ScreenMap(app: app, window: app, display: CGRect(x: 0, y: 0, width: 1280, height: 720), size: CGSize(width: 1280, height: 720),
                      elements: items.enumerated().map { ScreenElement(id: $0 + 1, role: $1.0, label: $1.1, frame: CGRect(x: 20 + 120 * $0, y: 20, width: 100, height: 24)) })
        }
        let tabs = screen("Google Chrome", ["Journal - Maya Fielding", "Excalidraw", "Inbox", "Harbourlight map"].flatMap { [("tab", $0), ("button", "Close " + $0)] })
        let studio = screen("FL Studio", [("button", "Mixer"), ("button", "Fruity Reeverb 2"), ("button", "Channel rack")])
        let spotify = screen("Spotify", [("button", "Previous"), ("button", "Next"), ("button", "Play")])
        let marks = screen("Google Chrome", [("link", "GitHub"), ("link", "Vercel"), ("link", "Supabase")])
        func clicked(_ c: [Command]) -> Set<Int> { Set(c.compactMap { if case .click(.element(let n), _) = $0 { return n }; return nil }) }
        let cases: [(String, [String], ScreenMap, ([Command]) -> Bool)] = [
            ("Close the Maya Feeling town, the Excalador Tavern and the harbour like town.", ["Close Maya Fielding tag the Excalidraw tab in the harbour light town"], tabs,
             { clicked($0) == [2, 4, 8] }),
            ("Where do I change the Rebbe NFL's studio?", ["Where do I change the Reverb FL Studio?"], studio,
             { $0.contains { if case .mark(_, .element(2), _) = $0 { return true }; if case .click(.element(2), _) = $0 { return true }; return false } }),
            ("Turn it down a bit and then skip this on.", ["Turn it down a bit, then skip this song"], spotify,
             { c in c.contains(.media(.quieter)) && (c.contains(.media(.next)) || clicked(c).contains(2)) }),
            ("Go to vessel and open the tandem project.", ["Go to end of the project"], marks,
             { c in clicked(c).contains(2) || c.contains { if case .url(let u) = $0 { return u.contains("vercel") }; return false } }),
            ("So much like the one, the one, the meal.", [], marks,
             { c in !c.contains(where: \.controlsMac) }),
        ]
        try await p.begin(system: Prompt.system(instructions: "", memory: [], guide: false))
        var passed = 0
        for (request, also, map, expected) in cases {
            var parser = CommandStream(), commands: [Command] = []
            for try await d in try await p.stream(Turn(text: "USER: \(request)\(Prompt.spoken(also: also))\nTEACHING MODE OFF. Follow the user's request.\n\(map.describe())")) { commands += parser.feed(d) }
            commands += parser.finish()
            let ok = expected(commands)
            passed += ok ? 1 : 0
            print("\(ok ? "ok  " : "MISS") \(request) -> \(commands)")
        }
        await p.shutdown()
        XCTAssertGreaterThanOrEqual(passed, 4)
    }

    /// Requests that went wrong in real use.
    func testEverydayRequests() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let kind = env["TANDEM_LIVE"].flatMap(ProviderKind.init) else { throw XCTSkip("set TANDEM_LIVE to run") }
        let p = ProviderConfig(kind: kind, model: env["TANDEM_MODEL"] ?? "", key: env["TANDEM_KEY"] ?? "").make()
        func screen(_ window: String, _ items: [(String, String)]) -> ScreenMap {
            ScreenMap(app: "Google Chrome", window: window, display: CGRect(x: 0, y: 0, width: 1280, height: 720), size: CGSize(width: 1280, height: 720),
                      elements: items.enumerated().map { ScreenElement(id: $0 + 1, role: $1.0, label: $1.1, frame: CGRect(x: 100, y: 60 + 60 * $0, width: 400, height: 30)) })
        }
        let video = screen("YouTube", [("heading", "How Bridges Are Built"), ("button", "Subscribe"), ("button", "Share")])
        let feed = screen("YouTube", [("link", "Ten pasta recipes"), ("link", "Learn guitar in a week"), ("link", "Morning news")])
        let board = screen("Excalidraw", [("radio", "Rectangle"), ("radio", "Ellipse"), ("radio", "Draw"), ("button", "Library")])
        let cases: [(String, ScreenMap, ([Command]) -> Bool)] = [
            ("Highlight the title", video, { c in c.contains { if case .mark(_, .element(1), _) = $0 { return true }; return false } }),
            ("Scroll until you see a video about chess", feed, { c in
                c.contains { if case .scroll = $0 { return true }; return false } && !c.contains { if case .done = $0 { return true }; return false } }),
            ("Draw a robot on this whiteboard", board, { c in c.contains(where: \.controlsMac) && !c.contains { if case .sketch = $0 { return true }; return false } }),
        ]
        try await p.begin(system: Prompt.system(instructions: "", memory: [], guide: false))
        var passed = 0
        for (request, map, expected) in cases {
            var parser = CommandStream(), commands: [Command] = []
            for try await d in try await p.stream(Turn(text: "USER: \(request)\nTEACHING MODE OFF. Follow the user's request.\n\(map.describe())")) { commands += parser.feed(d) }
            commands += parser.finish()
            let ok = expected(commands)
            passed += ok ? 1 : 0
            print("\(ok ? "ok  " : "MISS") \(request) -> \(commands)")
        }
        await p.shutdown()
        XCTAssertGreaterThanOrEqual(passed, 2)
    }
}
