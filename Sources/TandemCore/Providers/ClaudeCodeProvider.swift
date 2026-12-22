import Foundation

/// Talks to the Claude Code CLI the user installed and signed in to. Tandem never sees the
/// login: it starts the unmodified program and exchanges messages with it. All of its tools are
/// switched off, so it can only answer with text.
public actor ClaudeCodeProvider: ModelProvider {
    private let model: String
    private let effort: String
    private var system = ""
    private var process: LineProcess?
    private var reader: Task<Void, Never>?
    private var current: AsyncThrowingStream<String, Error>.Continuation?
    private var sawText = false
    /// Turns that were cancelled but whose final message has not arrived yet.
    private var stale = 0
    private var sent = 0
    private var forgotten = false

    public init(model: String, effort: String = "low") { self.model = model; self.effort = effort }

    public func begin(system: String) async throws {
        if process?.isRunning == true, sent == 0, system == self.system { return }
        self.system = system
        try start()
        prime()
    }

    /// The first request of a conversation is slow because nothing has read the instructions yet. One tiny
    /// request ahead of time means the user's first is as quick as the rest. Its answer is thrown away.
    private func prime() {
        stale += 1
        process?.send(["type": "user", "message": ["role": "user", "content": [["type": "text", "text": "Connection check. Reply only: done"]]]])
    }

    private func start() throws {
        stop()
        guard let path = ToolLocator.claude() else {
            throw ProviderError("Claude Code is not installed. Get it from claude.com/claude-code, then run “claude auth login”.")
        }
        let p = try LineProcess(path: path, arguments: [
            "-p", "--input-format", "stream-json", "--output-format", "stream-json", "--include-partial-messages",
            "--verbose", "--model", model, "--effort", effort, "--tools", "", "--safe-mode", "--strict-mcp-config",
            "--no-session-persistence", "--system-prompt", system,
        ], environment: ToolLocator.environment(removing: ["CLAUDE", "ANTHROPIC_"]))
        process = p
        reader = Task { [weak self] in
            for await message in p.lines { await self?.handle(message, from: p) }
            await self?.ended(p)
        }
    }

    public func stream(_ turn: Turn) async throws -> AsyncThrowingStream<String, Error> {
        if process?.isRunning != true || sent > 300_000 {
            forgotten = sent > 0
            try start()
        }
        var content: [[String: Any]] = []
        for image in turn.images {
            content.append(["type": "image", "source": ["type": "base64", "media_type": "image/jpeg",
                                                         "data": image.base64EncodedString()]])
        }
        content.append(["type": "text", "text": turn.text])
        let (stream, continuation) = AsyncThrowingStream<String, Error>.makeStream()
        current = continuation
        sawText = false
        sent += turn.text.count + turn.pictureSize
        process?.send(["type": "user", "message": ["role": "user", "content": content]])
        return stream
    }

    private func handle(_ m: [String: Any], from p: LineProcess) {
        guard p === process else { return }
        switch m["type"] as? String {
        case "stream_event" where stale == 0:
            if let event = m["event"] as? [String: Any], let delta = event["delta"] as? [String: Any],
               delta["type"] as? String == "text_delta", let text = delta["text"] as? String {
                sawText = true
                current?.yield(text)
            }
        case "result":
            if stale > 0 { stale -= 1; return }
            let text = m["result"] as? String ?? ""
            if m["is_error"] as? Bool == true || (!sawText && m["subtype"] as? String != "success") {
                current?.finish(throwing: ProviderError(Self.explain(text)))
            } else {
                // Login problems arrive as a "successful" reply with no streamed text.
                if !sawText, text.localizedCaseInsensitiveContains("authenticate") {
                    current?.finish(throwing: ProviderError(Self.explain(text)))
                } else {
                    if !sawText, !text.isEmpty { current?.yield(text) }
                    current?.finish()
                }
            }
            current = nil
        default: break
        }
    }

    static func explain(_ text: String) -> String {
        let t = text.lowercased()
        if t.contains("authenticate") || t.contains("login") || t.contains("log in") {
            return "Claude Code needs you to sign in. Run “claude auth login” in Terminal, then try again."
        }
        return text.isEmpty ? "Claude Code stopped without an answer." : text
    }

    private func ended(_ p: LineProcess) {
        guard p === process else { return }
        current?.finish(throwing: ProviderError("Claude Code closed unexpectedly."))
        current = nil
        process = nil
    }

    public func cancel() {
        guard let c = current else { return }
        c.finish()
        current = nil
        stale += 1
        process?.send(["type": "control_request", "request_id": UUID().uuidString, "request": ["subtype": "interrupt"]])
    }

    private func stop() {
        reader?.cancel()
        let old = process
        process = nil
        old?.stop()
        current?.finish()
        current = nil
        stale = 0
        sent = 0
    }

    public func shutdown() { stop() }
    public func takeForgotten() -> Bool {
        defer { forgotten = false }
        return forgotten || sent > 300_000 || process?.isRunning != true
    }
}
