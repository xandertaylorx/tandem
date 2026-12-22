import Foundation

/// Anthropic, OpenAI-compatible and Ollama endpoints over one kept-alive connection.
public actor HTTPProvider: ModelProvider {
    private struct Message { var role: String; var text: String; var images: [Data] }
    private enum Wire { case anthropic, openai, ollama }

    private let config: ProviderConfig
    private let wire: Wire
    private let session: URLSession
    private var system = ""
    private var history: [Message] = []
    private var task: Task<Void, Never>?
    private var generation = 0
    private var forgotten = false
    /// Optional request fields this server has rejected, so they are not sent again.
    private var rejected: Set<String> = []

    public init(config: ProviderConfig) {
        self.config = config
        wire = config.kind == .anthropic ? .anthropic : config.kind == .ollama ? .ollama : .openai
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 120
        c.waitsForConnectivity = false
        session = URLSession(configuration: c)
    }

    /// Local models run with smaller contexts, so old screens are dropped sooner.
    private var budget: Int { config.kind.isLocal ? 24_000 : 160_000 }

    public func begin(system: String) async throws {
        cancel()
        self.system = system
        history = []
        if config.model.isEmpty { throw ProviderError("Choose a model for \(config.kind.title) in Settings.") }
        if config.kind.needsKey, config.key.isEmpty { throw ProviderError("Add your API key in Settings.") }
        if wire == .ollama {
            // Loads the model and reads the system prompt into its cache before the first request.
            var body = ollamaBody(messages: [["role": "system", "content": system]])
            body["stream"] = false
            body["options"] = (body["options"] as? [String: Any] ?? [:]).merging(["num_predict": 1]) { $1 }
            let r = try request("api/chat", body)
            Task { _ = try? await session.data(for: r) }
        }
    }

    public func stream(_ turn: Turn) async throws -> AsyncThrowingStream<String, Error> {
        cancel()
        history.append(Message(role: "user", text: turn.text, images: turn.images))
        prune(fullText: turn.fullText)
        generation += 1
        let mine = generation
        let (stream, continuation) = AsyncThrowingStream<String, Error>.makeStream()
        task = Task {
            var answer = ""
            do {
                try await run { answer += $0; continuation.yield($0) }
                record(answer, mine)
                continuation.finish()
            } catch {
                record(answer, mine)
                continuation.finish(throwing: Task.isCancelled ? nil : Self.friendly(error, config))
            }
        }
        return stream
    }

    private func record(_ answer: String, _ turn: Int) {
        guard turn == generation, !answer.isEmpty else { return }
        history.append(Message(role: "assistant", text: answer, images: []))
    }

    /// Dropping old screens breaks the provider's prompt cache, so it happens rarely and in bulk.
    private func prune(fullText: String?) {
        let size = history.reduce(0) { $0 + $1.text.count }
        let images = history.reduce(0) { $0 + $1.images.count }
        let trimText = size > budget || history.count > 60
        guard trimText || images > (config.kind.isLocal ? 2 : 16) else { return }
        for i in history.indices.dropLast() {
            history[i].images = []
            if trimText, history[i].role == "user", let cut = history[i].text.range(of: "\nAPP ") {
                history[i].text = history[i].text[..<cut.lowerBound] + "\n(earlier screen omitted)"
                forgotten = true
            }
        }
        if trimText, let fullText {
            history[history.count - 1].text = fullText
            forgotten = false
        }
        // Bound long games and watches even when the action summaries alone exceed the budget.
        if trimText {
            var remaining = budget, keep = 0
            for message in history.reversed().prefix(40) {
                if keep > 0 && message.text.count > remaining { break }
                remaining -= message.text.count
                keep += 1
            }
            history.removeFirst(history.count - keep)
        }
        while let f = history.first, f.role != "user" { history.removeFirst() }
    }

    public func takeForgotten() -> Bool { defer { forgotten = false }; return forgotten }

    public func cancel() {
        task?.cancel()
        task = nil
    }

    public func shutdown() { cancel(); session.invalidateAndCancel() }

    // MARK: Requests

    private func request(_ path: String, _ body: [String: Any]) throws -> URLRequest {
        guard let base = URL(string: config.baseURL) else { throw ProviderError("The server address is not valid.") }
        var r = URLRequest(url: base.appendingPathComponent(path))
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        Self.authorize(&r, config)
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        return r
    }

    static func authorize(_ r: inout URLRequest, _ config: ProviderConfig) {
        guard !config.key.isEmpty else { return }
        if config.kind == .anthropic {
            r.setValue(config.key, forHTTPHeaderField: "x-api-key")
            r.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        } else { r.setValue("Bearer " + config.key, forHTTPHeaderField: "Authorization") }
    }

    private func ollamaBody(messages: [[String: Any]]) -> [String: Any] {
        var b: [String: Any] = ["model": config.model, "messages": messages, "stream": true, "keep_alive": "30m",
                                "options": ["temperature": 0, "num_ctx": 16_384]]
        if !rejected.contains("think") { b["think"] = false }
        return b
    }

    private func body() -> (String, [String: Any]) {
        switch wire {
        case .ollama:
            let m: [[String: Any]] = [["role": "system", "content": system]] + history.map {
                var d: [String: Any] = ["role": $0.role, "content": $0.text]
                if !$0.images.isEmpty { d["images"] = $0.images.map { $0.base64EncodedString() } }
                return d
            }
            return ("api/chat", ollamaBody(messages: m))
        case .openai:
            let m: [[String: Any]] = [["role": "system", "content": system]] + history.map {
                if $0.images.isEmpty { return ["role": $0.role, "content": $0.text] }
                let pictures: [[String: Any]] = $0.images.map {
                    ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64," + $0.base64EncodedString()]]
                }
                return ["role": $0.role, "content": pictures + [["type": "text", "text": $0.text]]]
            }
            var b: [String: Any] = ["model": config.model, "messages": m, "stream": true]
            if config.kind == .openai {
                if !rejected.contains("reasoning_effort") { b["reasoning_effort"] = config.effort }
                if config.fast, !rejected.contains("service_tier") { b["service_tier"] = "priority" }
            }
            return ("chat/completions", b)
        case .anthropic:
            let m: [[String: Any]] = history.map {
                var c: [[String: Any]] = []
                for i in $0.images {
                    c.append(["type": "image", "source": ["type": "base64", "media_type": "image/jpeg",
                                                           "data": i.base64EncodedString()]])
                }
                c.append(["type": "text", "text": $0.text])
                return ["role": $0.role, "content": c]
            }
            var b: [String: Any] = [
                "model": config.model, "max_tokens": config.effort == "low" ? 8_192 : 32_000, "stream": true, "messages": m,
                "system": [["type": "text", "text": system, "cache_control": ["type": "ephemeral"]]],
                "cache_control": ["type": "ephemeral"],
            ]
            if let t = Self.thinking(config.model) { b["thinking"] = ["type": t] }
            if Self.supportsEffort(config.model) { b["output_config"] = ["effort": config.effort] }
            if config.fast, config.model == "claude-opus-5-5" { b["speed"] = "fast" }
            return ("messages", b)
        }
    }

    /// The setting that gives the quickest first token, which differs by model family.
    static func thinking(_ model: String) -> String? {
        if model.hasPrefix("claude-sonnet-5-5") { return "between_tools" }
        let off = ["claude-haiku-5-5", "claude-sonnet-5", "claude-opus-4-8", "claude-opus-4-7"]
        return off.contains(model) ? "disabled" : nil
    }

    static func supportsEffort(_ model: String) -> Bool {
        !["claude-haiku-4", "claude-sonnet-4-5", "claude-3"].contains { model.hasPrefix($0) }
    }

    // MARK: Streaming

    private func run(_ emit: (String) -> Void) async throws {
        while true {
            let (path, payload) = body()
            let (bytes, response) = try await session.bytes(for: try request(path, payload))
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 200 { return try await read(bytes, emit) }
            var data = Data()
            for try await b in bytes { data.append(b); if data.count > 20_000 { break } }
            let message = Self.errorMessage(data) ?? "The server answered with status \(status)."
            // Retry once without an optional field the server does not know.
            if status == 400, let field = ["think", "reasoning_effort", "service_tier"].first(where: {
                payload[$0] != nil && message.contains($0 == "think" ? "think" : $0)
            }) { rejected.insert(field); continue }
            throw ProviderError(Self.explain(status, message, config))
        }
    }

    private func read(_ bytes: URLSession.AsyncBytes, _ emit: (String) -> Void) async throws {
        for try await line in bytes.lines {
            try Task.checkCancellation()
            var payload = Substring(line)
            if wire != .ollama {
                guard line.hasPrefix("data:") else { continue }
                payload = line.dropFirst(5).drop { $0 == " " }
                if payload == "[DONE]" { return }
            }
            guard let o = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any] else { continue }
            if let e = o["error"] {
                throw ProviderError((e as? [String: Any])?["message"] as? String ?? e as? String ?? "The model reported an error.")
            }
            switch wire {
            case .ollama:
                if let t = (o["message"] as? [String: Any])?["content"] as? String, !t.isEmpty { emit(t) }
                if o["done"] as? Bool == true { return }
            case .openai:
                let choice = (o["choices"] as? [[String: Any]])?.first
                if let t = (choice?["delta"] as? [String: Any])?["content"] as? String, !t.isEmpty { emit(t) }
            case .anthropic:
                let d = o["delta"] as? [String: Any]
                if d?["type"] as? String == "text_delta", let t = d?["text"] as? String { emit(t) }
                if d?["stop_reason"] as? String == "refusal" { throw ProviderError("The model declined this request.") }
                if o["type"] as? String == "message_stop" { return }
            }
        }
    }

    static func errorMessage(_ data: Data) -> String? {
        guard let o = try? JSONSerialization.jsonObject(with: data) else { return nil }
        let d = (o as? [String: Any]) ?? (o as? [[String: Any]])?.first
        return (d?["error"] as? [String: Any])?["message"] as? String ?? d?["error"] as? String
    }

    static func explain(_ status: Int, _ message: String, _ c: ProviderConfig) -> String {
        switch status {
        case 401, 403: return "\(c.kind.title): the key was not accepted. Check it in Settings."
        case 404: return "\(c.kind.title): “\(c.model)” was not found. Choose another model in Settings."
        case 429: return "\(c.kind.title): rate limit reached. \(message)"
        default: return message
        }
    }

    static func friendly(_ error: Error, _ c: ProviderConfig) -> Error {
        guard let e = error as? URLError else { return error }
        if c.kind.isLocal, [.cannotConnectToHost, .networkConnectionLost, .cannotFindHost].contains(e.code) {
            return ProviderError("Nothing is answering at \(c.baseURL). Start \(c.kind == .ollama ? "Ollama" : "the local server") and try again.")
        }
        return ProviderError(e.localizedDescription)
    }
}

/// Lists the models a provider offers, for the picker in Settings.
public enum ModelCatalog {
    public static func list(_ c: ProviderConfig) async throws -> [String] {
        switch c.kind {
        case .claudeSubscription: return ["haiku", "sonnet", "opus"]
        case .chatgptSubscription:
            let p = CodexProvider(model: "", fast: false)
            do {
                let models = try await p.models().filter(\.images).map(\.id)
                await p.shutdown()
                return models
            } catch { await p.shutdown(); throw error }
        case .ollama: return try await fetch(c, "api/tags", "models", "name")
        default: return try await fetch(c, "models", "data", "id")
        }
    }

    private static func fetch(_ c: ProviderConfig, _ path: String, _ list: String, _ field: String) async throws -> [String] {
        guard let url = URL(string: c.baseURL) else { throw ProviderError("The server address is not valid.") }
        var r = URLRequest(url: url.appendingPathComponent(path), timeoutInterval: 8)
        HTTPProvider.authorize(&r, c)
        do {
            let (data, response) = try await URLSession.shared.data(for: r)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else {
                throw ProviderError(HTTPProvider.explain(status, HTTPProvider.errorMessage(data) ?? "Status \(status)", c))
            }
            let o = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            return (o?[list] as? [[String: Any]] ?? []).compactMap { $0[field] as? String }
        } catch { throw HTTPProvider.friendly(error, c) }
    }

    /// Whether an Ollama model can read images. Other providers are assumed to.
    public static func seesImages(_ c: ProviderConfig) async -> Bool {
        guard c.kind == .ollama, let url = URL(string: c.baseURL) else { return true }
        var r = URLRequest(url: url.appendingPathComponent("api/show"), timeoutInterval: 5)
        r.httpMethod = "POST"
        r.httpBody = try? JSONSerialization.data(withJSONObject: ["model": c.model])
        guard let (data, _) = try? await URLSession.shared.data(for: r),
              let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        return (o["capabilities"] as? [String])?.contains("vision") ?? false
    }
}
