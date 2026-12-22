import Foundation

public struct Turn: Sendable {
    public var text: String
    /// JPEGs of the screen, oldest first, when the model needs pixels. Several in a row show movement.
    public var images: [Data]
    /// A self-contained version of this turn if a provider has to drop earlier screen maps.
    public var fullText: String?
    public init(text: String, images: [Data] = [], fullText: String? = nil) {
        self.text = text; self.images = images; self.fullText = fullText
    }
    /// Roughly what the pictures cost, in characters of text.
    var pictureSize: Int { images.reduce(0) { $0 + min(6_000, $1.count / 12) } }
}

/// A model behind one conversation. Implementations keep their connection or process warm
/// between turns, because start-up cost is most of the wait on short replies.
public protocol ModelProvider: Actor {
    /// Starts a fresh conversation and warms up whatever it can.
    func begin(system: String) async throws
    func stream(_ turn: Turn) async throws -> AsyncThrowingStream<String, Error>
    func cancel() async
    func shutdown() async
    /// True once if earlier screens were dropped from context, so the next map must be complete.
    func takeForgotten() -> Bool
}

public struct ProviderError: LocalizedError, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

public enum ProviderKind: String, CaseIterable, Codable, Sendable, Identifiable {
    case claudeSubscription, chatgptSubscription, ollama, local, anthropic, openai, compatible
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .claudeSubscription: return "Claude subscription"
        case .chatgptSubscription: return "ChatGPT subscription"
        case .ollama: return "Ollama"
        case .local: return "LM Studio or other local server"
        case .anthropic: return "Anthropic API key"
        case .openai: return "OpenAI API key"
        case .compatible: return "OpenRouter, Gemini or other API"
        }
    }

    public var needsKey: Bool { [.anthropic, .openai, .compatible].contains(self) }
    public var isLocal: Bool { self == .ollama || self == .local }

    public var defaultURL: String {
        switch self {
        case .ollama: return "http://127.0.0.1:11434"
        case .local: return "http://127.0.0.1:1234/v1"
        case .anthropic: return "https://api.anthropic.com/v1"
        case .openai: return "https://api.openai.com/v1"
        case .compatible: return "https://openrouter.ai/api/v1"
        default: return ""
        }
    }

    public var defaultModel: String {
        switch self {
        case .claudeSubscription: return "haiku"
        case .anthropic: return "claude-haiku-5-5"
        default: return ""
        }
    }
}

public struct ProviderConfig: Equatable, Sendable {
    public var kind: ProviderKind
    public var model: String
    public var baseURL: String
    public var key: String
    /// Ask for the provider's priority tier where it has one.
    public var fast: Bool
    /// How hard the model thinks, where it can be told.
    public var effort = "low"
    public init(kind: ProviderKind, model: String, baseURL: String = "", key: String = "", fast: Bool = false) {
        self.kind = kind; self.model = model.isEmpty ? kind.defaultModel : model
        self.baseURL = baseURL.isEmpty ? kind.defaultURL : baseURL; self.key = key; self.fast = fast
    }

    public func make() -> any ModelProvider {
        switch kind {
        case .claudeSubscription: return ClaudeCodeProvider(model: model, effort: effort)
        case .chatgptSubscription: return CodexProvider(model: model, fast: fast, effort: effort)
        default: return HTTPProvider(config: self)
        }
    }
}
