import Foundation

/// Talks to OpenAI's Codex through its app-server protocol, using the ChatGPT sign-in the user
/// already has. The copy inside ChatGPT.app works, so most people have nothing to install.
public actor CodexProvider: ModelProvider {
    public struct Model: Sendable { public let id: String; public let isDefault: Bool; public let images: Bool }

    private let model: String
    private let fast: Bool
    private let effort: String
    /// Only searches the web, and answers with what was found, as JSON.
    private let web: Bool
    private var system = ""
    private var quick: String?
    private var process: LineProcess?
    private var reader: Task<Void, Never>?
    private var nextID = 0
    private var pending: [Int: CheckedContinuation<[String: Any], Error>] = [:]
    private var threadID: String?
    private var turnID: String?
    private var current: AsyncThrowingStream<String, Error>.Continuation?
    private var finishedTurn: CheckedContinuation<Void, Never>?
    private var running = false
    private var sent = 0
    private var forgotten = false

    public init(model: String, fast: Bool, effort: String = "low", web: Bool = false) { self.model = model; self.fast = fast; self.effort = effort; self.web = web }

    public func begin(system: String) async throws {
        if threadID != nil, sent == 0, system == self.system, process?.isRunning == true { return }
        self.system = system
        try await connect()
        try await startThread()
    }

    private func connect() async throws {
        if process?.isRunning == true { return }
        guard let path = ToolLocator.codex() else {
            throw ProviderError("Codex was not found. Install the ChatGPT app or the Codex CLI and sign in.")
        }
        let p = try LineProcess(path: path, arguments: ["app-server"] + Self.unused.filter { !web || $0 != "code_mode_host" }.flatMap { ["-c", "features.\($0)=false"] },
                                environment: ToolLocator.environment(removing: ["OPENAI_", "CODEX_"]))
        process = p
        reader = Task { [weak self] in
            for await message in p.lines { await self?.handle(message, from: p) }
            await self?.ended(p)
        }
        _ = try await request("initialize", ["clientInfo": ["name": "tandem", "title": "Tandem", "version": "0.1.0"]])
        p.send(["method": "initialized", "params": [:] as [String: Any]])
    }

    /// Codex comes with tools of its own, and would rather use them than answer in Tandem's commands.
    /// They are switched off for this process only; the user's Codex settings are not touched.
    private static let unused = [
        "apps", "browser_use", "browser_use_external", "browser_use_full_cdp_access", "computer_use", "goals", "hooks",
        "image_generation", "in_app_browser", "in_app_local_automation", "multi_agent", "plugins", "remote_plugin", "shell_tool",
        "unified_exec", "sleep_tool", "tool_suggest", "view_image", "code_mode_host",
    ]

    private func startThread() async throws {
        var config: [String: Any] = ["web_search": web ? "live" : "disabled"]
        // Tool servers the user added to Codex are left out too.
        if let r = try? await request("config/read", ["includeLayers": false], limit: 2),
           let servers = (r["config"] as? [String: Any])?["mcp_servers"] as? [String: Any] {
            for name in servers.keys { config["mcp_servers.\(name).enabled"] = false }
        }
        var params: [String: Any] = [
            "cwd": FileManager.default.temporaryDirectory.appendingPathComponent("tandem-session").path,
            "ephemeral": true, "approvalPolicy": "never", "sandbox": "read-only", "baseInstructions": system,
            "config": config,
        ]
        if let chosen = await chosenModel() { params["model"] = chosen }
        if fast { params["serviceTier"] = "priority" }
        let result = try await request("thread/start", params)
        threadID = (result["thread"] as? [String: Any])?["id"] as? String
        sent = 0
        if threadID == nil { throw ProviderError("Codex did not start a conversation.") }
    }

    /// The small, quick model is OpenAI's counterpart to Haiku. Lists come newest first. With none
    /// on offer, Codex picks its own default.
    public static func quickest(_ ids: [String]) -> String? {
        ids.first { $0.contains("luna") } ?? ids.first { $0.contains("mini") }
    }

    private func chosenModel() async -> String? {
        if !model.isEmpty { return model }
        if quick == nil { quick = (try? await models()).flatMap { Self.quickest($0.filter(\.images).map(\.id)) } }
        return quick
    }

    public func models() async throws -> [Model] {
        try await connect()
        let data = try await request("model/list", [:])["data"] as? [[String: Any]] ?? []
        return data.compactMap { m in
            (m["id"] as? String).map {
                Model(id: $0, isDefault: m["isDefault"] as? Bool ?? false,
                      images: (m["inputModalities"] as? [String])?.contains("image") ?? true)
            }
        }
    }

    public func stream(_ turn: Turn) async throws -> AsyncThrowingStream<String, Error> {
        if process?.isRunning != true || threadID == nil || sent > 600_000 {
            forgotten = sent > 0
            try await connect()
            try await startThread()
        }
        if running { await waitForTurnEnd() }
        try Task.checkCancellation()
        guard let threadID else { throw ProviderError("The Codex conversation ended. Try again.") }
        var input: [[String: Any]] = []
        for image in turn.images {
            input.append(["type": "image", "url": "data:image/jpeg;base64," + image.base64EncodedString()])
        }
        input.append(["type": "text", "text": turn.text])
        sent += turn.text.count + turn.pictureSize
        let (stream, continuation) = AsyncThrowingStream<String, Error>.makeStream()
        current = continuation
        running = true
        turnID = nil
        do {
            let r = try await request("turn/start", ["threadId": threadID, "input": input, "effort": effort])
            if turnID == nil { turnID = (r["turn"] as? [String: Any])?["id"] as? String }
            // Cancelled while the request was in flight.
            if current == nil, running { interrupt() }
        } catch {
            shutdown()
            throw error
        }
        return stream
    }

    private func request(_ method: String, _ params: [String: Any], limit: Double? = 30) async throws -> [String: Any] {
        guard let p = process else { throw ProviderError("Codex is not running.") }
        nextID += 1
        let id = nextID
        return try await withCheckedThrowingContinuation { c in
            pending[id] = c
            p.send(["id": id, "method": method, "params": params])
            // Other versions of Codex may never answer a question they do not know.
            if let limit { Task { try? await Task.sleep(for: .seconds(limit)); giveUp(id) } }
        }
    }

    private func giveUp(_ id: Int) { pending.removeValue(forKey: id)?.resume(throwing: ProviderError("Codex did not answer.")) }

    private func handle(_ m: [String: Any], from p: LineProcess) {
        guard p === process else { return }
        guard let method = m["method"] as? String else {
            guard let id = m["id"] as? Int, let c = pending.removeValue(forKey: id) else { return }
            if let e = m["error"] as? [String: Any] {
                c.resume(throwing: ProviderError(e["message"] as? String ?? "Codex reported an error."))
            } else { c.resume(returning: m["result"] as? [String: Any] ?? [:]) }
            return
        }
        if let id = m["id"] {
            // Codex is asking to run something. Tandem only wants text from it, so always refuse.
            p.send(["id": id, "error": ["code": -32601, "message": "Not supported"]])
            return
        }
        let params = m["params"] as? [String: Any] ?? [:]
        if let incoming = params["threadId"] as? String, incoming != threadID { return }
        if let turnID, let incoming = params["turnId"] as? String, incoming != turnID { return }
        switch method {
        case "turn/started":
            turnID = (params["turn"] as? [String: Any])?["id"] as? String
        case "item/completed" where web:
            // Codex runs its search through its code host, which has no other tool to use here.
            guard let item = params["item"] as? [String: Any], item["type"] as? String == "webSearch", let r = item["results"] as? [[String: Any]], !r.isEmpty,
                  let data = try? JSONSerialization.data(withJSONObject: r) else { return }
            current?.yield(String(decoding: data, as: UTF8.self))
            current?.finish()
            current = nil
        case "item/agentMessage/delta" where !web:
            if let text = params["delta"] as? String { current?.yield(text) }
        case "item/completed":
            // Separate messages in one turn do not end with a newline of their own.
            if (params["item"] as? [String: Any])?["type"] as? String == "agentMessage" { current?.yield("\n") }
        case "turn/completed":
            running = false
            let error = ((params["turn"] as? [String: Any])?["error"] as? [String: Any])?["message"] as? String
            if let error { current?.finish(throwing: ProviderError(error)) } else { current?.finish() }
            current = nil
            finishedTurn?.resume()
            finishedTurn = nil
        default: break
        }
    }

    private func ended(_ p: LineProcess) {
        guard p === process else { return }
        process = nil
        fail(ProviderError("Codex closed unexpectedly."))
    }

    private func fail(_ error: Error) {
        threadID = nil
        running = false
        current?.finish(throwing: error)
        current = nil
        finishedTurn?.resume()
        finishedTurn = nil
        let waiting = pending
        pending = [:]
        waiting.values.forEach { $0.resume(throwing: error) }
    }

    public func cancel() {
        guard let c = current else { return }
        c.finish()
        current = nil
        interrupt()
    }

    private func interrupt() {
        guard let threadID, let turnID, let process else { return }
        nextID += 1
        process.send(["id": nextID, "method": "turn/interrupt", "params": ["threadId": threadID, "turnId": turnID]])
    }

    private func waitForTurnEnd() async {
        let timeout = Task {
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled, finishedTurn != nil { shutdown() }
        }
        await withCheckedContinuation { finishedTurn = $0 }
        timeout.cancel()
    }

    public func shutdown() {
        let old = process
        process = nil
        reader?.cancel()
        old?.stop()
        fail(ProviderError("Stopped."))
    }

    public func takeForgotten() -> Bool {
        defer { forgotten = false }
        return forgotten || sent > 600_000 || process?.isRunning != true || threadID == nil
    }
}
