import XCTest
@testable import TandemCore

final class WebTests: XCTestCase {
    func testAsking() {
        XCTAssertEqual(Deed.split("I’ll look.\n<do-web>tides at Whitby</do-web>\n<do-page>https://example.com/a?b=1&c=2</do-page>"),
                       [.words("I’ll look."), .deed(.web("tides at Whitby")), .deed(.page("https://example.com/a?b=1&c=2"))])
        XCTAssertTrue(Chat.system(instructions: "", memory: [], web: Deed.web(onlyWikipedia: false)).contains("<do-web>"))
        XCTAssertTrue(Chat.system(instructions: "", memory: []).contains("browse the web"))
        XCTAssertFalse(Chat.system(instructions: "", memory: [], web: Deed.web(onlyWikipedia: false)).contains("browse the web"))
    }

    func testGuessesAndInventedLinksAreLeftOut() {
        let all = Deed.split("I’ll look.\n<do-web>x</do-web>\nResults: it is 4.\n<do-web>y</do-web>\nSo 4.")
        XCTAssertEqual(Deed.withoutGuesses(all), [.words("I’ll look."), .deed(.web("x")), .deed(.web("y"))])
        XCTAssertEqual(Deed.withoutGuesses([.words("a"), .deed(.run("ls")), .words("b")]).count, 3)
        XCTAssertEqual(Web.withoutInvented("A [B](https://www.b.com/x?a=1) and [C](https://c.com).", known: ["http://b.com/x"]), "A [B](https://www.b.com/x?a=1) and C.")
        let swift = "See [Swift](https://en.wikipedia.org/wiki/Swift_(programming_language))."
        XCTAssertEqual(Web.withoutInvented(swift, known: ["https://en.wikipedia.org/wiki/Swift_(programming_language)"]), swift)
        XCTAssertEqual(Web.withoutInvented(swift, known: []), "See Swift.")
        XCTAssertEqual(Web.cited(in: swift).map(\.url), ["https://en.wikipedia.org/wiki/Swift_(programming_language)"])
        XCTAssertEqual(Web.untracked("https://a.com/x?trk=1&id=2&utm_source=y"), "https://a.com/x?id=2")
        XCTAssertEqual(Web.untracked("https://a.com/x?trk=1"), "https://a.com/x")
    }

    func testOnlyThePublicWeb() throws {
        for bad in ["http://localhost/x", "http://printer.local", "file:///etc/passwd", "https://user:pass@example.com", "http://intranet/", "https://example.com:8080/", "javascript:alert(1)", "https://localhost./"] {
            XCTAssertThrowsError(try Web.checked(bad), bad)
        }
        XCTAssertEqual(try Web.checked("http://example.com/a").absoluteString, "https://example.com/a")
        XCTAssertEqual(try Web.checked("example.com").absoluteString, "https://example.com")
        for h in ["127.0.0.1", "10.1.2.3", "192.168.1.1", "172.20.0.1", "169.254.169.254", "100.64.0.1", "0.0.0.0", "::1", "fe80::1", "fd00::1", "::ffff:127.0.0.1", "2130706433"] { XCTAssertFalse(Web.isPublic(h), h) }
        for h in ["1.1.1.1", "172.32.0.1", "2606:4700:4700::1111"] { XCTAssertTrue(Web.isPublic(h), h) }
    }

    func testReadable() {
        let html = "<html><head><title>Tides &amp; times</title><style>p{}</style></head><body><nav>Home</nav><script>var a = '<p>no</p>'</script><h1>High water</h1><p>At <b>4:10</b>&nbsp;pm &#8211; bring\n boots.</p><ul><li>One</li><li>Two</li></ul><footer>Cookies</footer></body></html>"
        let p = Web.readable(html)
        XCTAssertEqual(p.title, "Tides & times")
        XCTAssertEqual(p.text, "High water\nAt 4:10 pm – bring boots.\n- One\n- Two")
        XCTAssertEqual(Web.entities("a & b &unknown; &#x41;&lt;"), "a & b &unknown; A<")
        for n in 0...html.count { _ = Web.readable(String(html.prefix(n))) }
    }

    func testAnswers() throws {
        let one: [String: Any] = ["type": "user", "tool_use_result": ["query": "q", "results": [["content": [["title": "A", "url": "https://a.com/1"], ["title": "", "url": "https://www.b.com/"], ["title": "Again", "url": "http://www.a.com/1/"]]], "It is **6.4**."]]]
        let f = try XCTUnwrap(Web.fromClaude(one))
        XCTAssertEqual(f.text, "It is **6.4**.")
        XCTAssertEqual(f.links, [.init(title: "A", url: "https://a.com/1"), .init(title: "b.com", url: "https://www.b.com/")])
        XCTAssertNil(Web.fromClaude(["type": "assistant"]))
        let c = Web.fromChatGPT(#"[{"title":"T","url":"https://t.org/x","snippet":"Words"}]"#)
        XCTAssertEqual(c.links.map(\.url), ["https://t.org/x"]); XCTAssertEqual(c.text, "T (t.org): Words")
        let a = Web.fromAPI(Data(#"{"content":[{"type":"server_tool_use"},{"type":"web_search_tool_result","content":[{"type":"web_search_result","url":"https://a.com","title":"A"}]},{"type":"text","text":"Yes."}]}"#.utf8))
        XCTAssertEqual(a.links.map(\.title), ["A"]); XCTAssertEqual(a.text, "Yes.")
        XCTAssertEqual(Web.fromAPI(Data(#"{"content":[{"type":"web_search_tool_result","content":{"type":"web_search_tool_result_error","error_code":"unavailable"}}]}"#.utf8)).links, [])
        let o = Web.fromAPI(Data(#"{"output":[{"type":"web_search_call"},{"type":"message","content":[{"type":"output_text","text":"Yes.","annotations":[{"type":"url_citation","url":"https://o.com","title":"O"}]}]}]}"#.utf8))
        XCTAssertEqual(o.links.map(\.title), ["O"]); XCTAssertEqual(o.text, "Yes.")
        let w = Web.fromWikipedia(Data(#"{"query":{"pages":[{"index":2,"title":"B","extract":"b","fullurl":"https://w/B"},{"index":1,"title":"A","extract":"a","fullurl":"https://w/A"}]}}"#.utf8))
        XCTAssertEqual(w.links.map(\.title), ["A", "B"]); XCTAssertEqual(w.text, "A: a\n\nB: b")
    }

    /// Only when asked for, because it goes out to the web.
    func testLive() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["TANDEM_LIVE"] != nil)
        let f = try await Web.search("Ada Lovelace", with: ProviderConfig(kind: .ollama, model: "", baseURL: "", key: ""))
        XCTAssertTrue(f.links.contains { $0.title == "Ada Lovelace" }); XCTAssertTrue(f.text.lowercased().contains("analytical engine"), f.text)
        let p = try await Web.read("http://en.wikipedia.org/wiki/Tide", limit: 3_000)
        XCTAssertTrue(p.title.contains("Tide"), p.title); XCTAssertTrue(p.text.contains("Moon"), p.text); XCTAssertLessThan(p.text.count, 3_100)
    }

    func testCited() {
        XCTAssertEqual(Web.cited(in: "One ([BBC](https://www.bbc.co.uk/a)). Two [BBC](https://bbc.co.uk/a/) and [x](file:///a)").map(\.host), ["bbc.co.uk"])
        XCTAssertEqual(Web.addresses(in: "see https://example.com/x, ok"), ["https://example.com/x"])
        XCTAssertEqual(Markdown.tidy("so ([BBC](https://bbc"), "so (BBC")
        XCTAssertEqual(Markdown.tidy("so [BB"), "so BB")
        XCTAssertEqual(Markdown.tidy("so [BBC](https://b.c) and"), "so [BBC](https://b.c) and")
    }
}

final class SyntaxTests: XCTestCase {
    private func kinds(_ code: String, _ l: String) -> [String: Syntax.Kind] {
        var d: [String: Syntax.Kind] = [:]
        for r in Syntax.runs(code, l) { d[r.text.trimmingCharacters(in: .whitespacesAndNewlines)] = r.kind }
        return d
    }

    func testColours() {
        let s = kinds("@State let a: Int = 0x1F // it's\nprint(\"hé \\\" x\", .default)", "swift")
        XCTAssertEqual(s["@State let"] ?? s["@State"], .keyword); XCTAssertEqual(s["Int"], .type); XCTAssertEqual(s["0x1F"], .number)
        XCTAssertEqual(s["// it's"], .comment); XCTAssertEqual(s["print"], .call); XCTAssertEqual(s["\"hé \\\" x\""], .string)
        XCTAssertEqual(kinds("{\"a\": \"b\", \"n\": true}", "json")["\"a\""], .type)
        XCTAssertEqual(kinds("{\"a\": \"b\"}", "json")["\"b\""], .string)
        XCTAssertEqual(kinds("select id from t -- all", "sql")["select"], .keyword)
        let sh = kinds("$ git commit -m \"x\" | wc # count\nNAME=me", "bash")
        XCTAssertEqual(sh["git"], .call); XCTAssertEqual(sh["-m"], .number); XCTAssertEqual(sh["wc"], .call); XCTAssertEqual(sh["# count"], .comment); XCTAssertEqual(sh["NAME"], .type)
        let h = kinds("<a href=\"x\">it's</a><script>let y = 1</script>", "html")
        XCTAssertEqual(h["<a"], .keyword); XCTAssertEqual(h["href"], .type); XCTAssertEqual(h["it's"], .plain); XCTAssertEqual(h["1"], .number)
        let c = kinds(".card { color: #fff; margin: 4px }", "css")
        XCTAssertEqual(c[".card"], .call); XCTAssertEqual(c["color"], .type); XCTAssertEqual(c["4px"], .number)
        XCTAssertEqual(kinds("name: it's\n- key: 1", "yaml")["name"], .type)
        XCTAssertEqual(Syntax.runs("+a\n-b\n c", "diff").map(\.kind), [.string, .keyword, .plain])
        XCTAssertEqual(Syntax.runs("just words", "").map(\.kind), [.plain])
        XCTAssertEqual(Syntax.name("ts"), "TypeScript"); XCTAssertEqual(Syntax.language(of: "src/a.test.js"), "js")
    }

    /// Whatever arrives, however little of it, nothing is lost and nothing fails.
    func testNothingIsLost() {
        let samples = ["let a = \"b\\", "/* x", "\"\"\"\nabc", "<div class='a' :x=\"1\"><!-- c --><style>.a{b:c}</style></div>", "a: 'b\n[x]\ny = 2", "$ echo ${A} $(ls -la) 'x' && B=1 c", "@media (x) { .a-b:hover { --c: 1.5em; } } // d", "é = 1..<3 # ü 'a' `b`", "<", "</", "$", "@", "#", "'", "fn x<'a>(b: &'a str) -> char { 'c' }"]
        for l in ["swift", "ts", "python", "rust", "sql", "bash", "dockerfile", "css", "scss", "html", "json", "yaml", "toml", "diff", "ruby", "php", "nonsense"] {
            for s in samples { for n in 0...s.count { let part = String(s.prefix(n)); XCTAssertEqual(Syntax.runs(part, l).map(\.text).joined(), part, l) } }
        }
    }

    func testBlocks() {
        let code = "/* a\nb\nc */ let x = 1\nlet y = 2\n"
        let cut = Syntax.blocks(Syntax.runs(code, "swift"), lines: 2)
        XCTAssertEqual(cut.map { $0.map(\.text).joined() }, ["/* a\nb", "c */ let x = 1\nlet y = 2", ""])
        XCTAssertEqual(cut[1].first, .init("c */", .comment))
    }

    func testQuickEnough() {
        let code = String(repeating: "func a(_ x: Int) -> String { return \"\\(x)\" } // more\n", count: 1_000)
        let began = Date()
        XCTAssertGreaterThan(Syntax.runs(code, "swift").count, 1_000)
        XCTAssertLessThan(Date().timeIntervalSince(began), 1.5)
    }
}
