import Network
import XCTest
@testable import TandemCore

/// Runs the providers against stand-ins that speak the same wire formats as the real programs.
final class ProviderTests: XCTestCase {
    private static let claude = #"""
    #!/usr/bin/env python3
    import sys, json, time, threading
    out = lambda o: (sys.stdout.write(json.dumps(o) + "\n"), sys.stdout.flush())
    stop = threading.Event(); n = [0]
    def answer(text, hold):
        for part in ["click", " 3\n", "done " + text]:
            if stop.is_set(): break
            out({"type": "stream_event", "event": {"type": "content_block_delta", "delta": {"type": "text_delta", "text": part}}})
            if hold: stop.wait(5)
        out({"type": "result", "subtype": "success", "is_error": False, "result": ""}); stop.clear()
    out({"type": "system", "subtype": "init"})
    worker = None
    for line in sys.stdin:
        m = json.loads(line)
        if m["type"] == "control_request": stop.set(); continue
        if worker: worker.join()
        t = m["message"]["content"][-1]["text"]
        if t == "login":
            out({"type": "result", "subtype": "success", "result": "Failed to authenticate: login expired"}); continue
        worker = threading.Thread(target=answer, args=(t, t == "slow")); worker.start()
    """#

    private static let codex = #"""
    #!/usr/bin/env python3
    import sys, json
    out = lambda o: (sys.stdout.write(json.dumps(o) + "\n"), sys.stdout.flush())
    n = 0; open_turn = None
    def end(t, err=None): out({"method": "turn/completed", "params": {"turn": {"id": t, "error": err}}})
    for line in sys.stdin:
        m = json.loads(line); k = m.get("method"); p = m.get("params", {})
        if k == "initialize": out({"id": m["id"], "result": {}})
        elif k == "config/read": out({"id": m["id"], "result": {"config": {"mcp_servers": {"extra": {}}}}})
        elif k == "thread/start":
            assert p["config"]["mcp_servers.extra.enabled"] is False
            out({"id": m["id"], "result": {"thread": {"id": "T"}}})
        elif k == "model/list": out({"id": m["id"], "result": {"data": [{"id": "m1", "isDefault": True, "inputModalities": ["text", "image"]}, {"id": "t", "inputModalities": ["text"]}]}})
        elif k == "turn/interrupt": out({"id": m["id"], "result": {}}); end(open_turn); open_turn = None
        elif k == "turn/start":
            n += 1; t = "t%d" % n; text = p["input"][-1]["text"]
            out({"id": m["id"], "result": {"turn": {"id": t}}})
            out({"method": "turn/started", "params": {"turn": {"id": t}}})
            if text == "limit": end(t, {"message": "usage limit"}); continue
            out({"method": "item/agentMessage/delta", "params": {"delta": "click 3\n"}})
            if text == "slow": open_turn = t; continue
            out({"method": "item/agentMessage/delta", "params": {"delta": "done " + text}})
            end(t)
    """#

    override class func setUp() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tandem-fakes-\(getpid())")
        try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (name, body) in [("claude", claude), ("codex", codex)] {
            let url = dir.appendingPathComponent(name)
            try! body.write(to: url, atomically: true, encoding: .utf8)
            try! FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
        setenv("PATH", dir.path + ":" + (ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"), 1)
    }

    private func collect(_ p: any ModelProvider, _ text: String) async throws -> String {
        var s = ""
        for try await d in try await p.stream(Turn(text: text)) { s += d }
        return s
    }

    private func exercise(_ p: any ModelProvider) async throws {
        try await p.begin(system: "s")
        let first = try await collect(p, "one")
        XCTAssertTrue(first.hasPrefix("click 3\ndone one"), first)
        // Cancel partway through, then make sure nothing leaks into the next answer.
        var it = try await p.stream(Turn(text: "slow")).makeAsyncIterator()
        _ = try await it.next()
        await p.cancel()
        let next = try await collect(p, "two")
        XCTAssertTrue(next.hasPrefix("click 3\ndone two"), next)
        XCTAssertFalse(next.contains("slow"))
    }

    func testClaudeCode() async throws {
        let p = ClaudeCodeProvider(model: "haiku")
        try await exercise(p)
        do { _ = try await collect(p, "login"); XCTFail("expected an error") } catch {
            XCTAssertTrue(error.localizedDescription.contains("claude auth login"), error.localizedDescription)
        }
        await p.shutdown()
    }

    func testCodex() async throws {
        let p = CodexProvider(model: "", fast: false)
        try await exercise(p)
        do { _ = try await collect(p, "limit"); XCTFail("expected an error") } catch {
            XCTAssertEqual(error.localizedDescription, "usage limit")
        }
        await p.shutdown()
        let models = try await ModelCatalog.list(ProviderConfig(kind: .chatgptSubscription, model: ""))
        XCTAssertEqual(models, ["m1"])
        XCTAssertEqual(CodexProvider.quickest(["gpt-6.3-astra", "gpt-6-luna", "gpt-5.6-luna"]), "gpt-6-luna")
        XCTAssertNil(CodexProvider.quickest(["gpt-6.3-astra"]))
    }

    /// A tiny HTTP server that replays canned responses and keeps what it was sent.
    private final class Server: @unchecked Sendable {
        let listener = try! NWListener(using: .tcp)
        var replies: [(Int, String)]
        var bodies: [[String: Any]] = []
        init(_ replies: [(Int, String)]) async {
            self.replies = replies
            listener.newConnectionHandler = { c in c.start(queue: .global()); self.receive(c, Data()) }
            await withCheckedContinuation { done in
                listener.stateUpdateHandler = { if case .ready = $0 { done.resume() } }
                listener.start(queue: .global())
            }
        }
        var url: String { "http://127.0.0.1:\(listener.port!.rawValue)/v1" }
        private func receive(_ c: NWConnection, _ so_far: Data) {
            c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { data, _, _, _ in
                guard let data else { return }
                let all = so_far + data
                guard let split = all.range(of: Data("\r\n\r\n".utf8)) else { return self.receive(c, all) }
                let head = String(decoding: all[..<split.lowerBound], as: UTF8.self).lowercased()
                let length = head.components(separatedBy: "content-length: ").last.flatMap { Int($0.prefix { $0.isNumber }) } ?? 0
                let body = all[split.upperBound...]
                guard body.count >= length else { return self.receive(c, all) }
                self.bodies.append((try? JSONSerialization.jsonObject(with: body) as? [String: Any]) ?? [:])
                let (status, text) = self.replies.removeFirst()
                let r = "HTTP/1.1 \(status) X\r\nContent-Type: text/event-stream\r\nContent-Length: \(text.utf8.count)\r\nConnection: close\r\n\r\n\(text)"
                c.send(content: Data(r.utf8), completion: .contentProcessed { _ in c.cancel() })
            }
        }
    }

    func testAnthropic() async throws {
        let ok = #"data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"click 3\n"}}"# + "\n\n" + #"data: {"type":"message_stop"}"# + "\n\n"
        let refusal = #"data: {"type":"message_delta","delta":{"stop_reason":"refusal"}}"# + "\n\n"
        let s = await Server([(200, ok), (200, refusal), (401, #"{"error":{"message":"bad"}}"#)])
        let p = HTTPProvider(config: ProviderConfig(kind: .anthropic, model: "", baseURL: s.url, key: "k"))
        try await p.begin(system: "s")
        let text = try await collect(p, "a")
        XCTAssertEqual(text, "click 3\n")
        XCTAssertEqual((s.bodies[0]["thinking"] as? [String: Any])?["type"] as? String, "disabled")
        for expected in ["declined", "not accepted"] {
            do { _ = try await collect(p, "b"); XCTFail("expected an error") } catch {
                XCTAssertTrue(error.localizedDescription.contains(expected), error.localizedDescription)
            }
        }
        XCTAssertEqual(HTTPProvider.thinking("claude-sonnet-5-5"), "between_tools")
        XCTAssertNil(HTTPProvider.thinking("claude-opus-5-5"))
    }

    func testOpenAIRetriesWithoutUnsupportedField() async throws {
        let ok = #"data: {"choices":[{"delta":{"content":"done hi"}}]}"# + "\n\ndata: [DONE]\n\n"
        let s = await Server([(400, #"{"error":{"message":"Unsupported parameter: reasoning_effort"}}"#), (200, ok)])
        let p = HTTPProvider(config: ProviderConfig(kind: .openai, model: "m", baseURL: s.url, key: "k"))
        try await p.begin(system: "s")
        let text = try await collect(p, "a")
        XCTAssertEqual(text, "done hi")
        XCTAssertNotNil(s.bodies[0]["reasoning_effort"])
        XCTAssertNil(s.bodies[1]["reasoning_effort"])
    }

    func testMissingKeyAndModelAreExplained() async {
        for c in [ProviderConfig(kind: .openai, model: "m"), ProviderConfig(kind: .ollama, model: "")] {
            do { try await c.make().begin(system: "s"); XCTFail("expected an error") } catch {
                XCTAssertTrue(error.localizedDescription.contains("Settings"))
            }
        }
    }
}
