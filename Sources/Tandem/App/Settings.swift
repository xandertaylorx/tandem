import AppKit
import Carbon.HIToolbox
import Security
import TandemCore

enum PictureMode: String, CaseIterable, Identifiable { case automatic, always, never; var id: String { rawValue } }

struct Shortcut: Hashable, Identifiable {
    let id: String
    let key: Int
    let modifiers: Int
    static let all = [
        Shortcut(id: "⌃Space", key: kVK_Space, modifiers: controlKey),
        Shortcut(id: "⌥Space", key: kVK_Space, modifiers: optionKey),
        Shortcut(id: "⌃⌥Space", key: kVK_Space, modifiers: controlKey | optionKey),
        Shortcut(id: "⇧⌘Space", key: kVK_Space, modifiers: shiftKey | cmdKey),
        Shortcut(id: "F5", key: kVK_F5, modifiers: 0),
    ]
}

/// Preferences. API keys live in the Keychain, everything else in user defaults.
@MainActor
final class Settings: ObservableObject {
    private let store = UserDefaults.standard
    var onChange: (() -> Void)?

    @Published var provider: ProviderKind { didSet { save("provider", provider.rawValue) } }
    @Published var models: [String: String] { didSet { save("models", models) } }
    @Published var urls: [String: String] { didSet { save("urls", urls) } }
    @Published var fast: Bool { didSet { save("fast", fast) } }
    @Published var speed: ActionSpeed { didSet { save("speed", speed.rawValue) } }
    @Published var pictures: PictureMode { didSet { save("pictures", pictures.rawValue) } }
    @Published var guide: Bool { didSet { save("guide", guide) } }
    @Published var speak: Bool { didSet { save("speak", speak) } }
    @Published var confirmAll: Bool { didSet { save("confirmAll", confirmAll) } }
    @Published var instructions: String { didSet { save("instructions", instructions) } }
    @Published var memory: [String] { didSet { save("memory", memory) } }
    @Published var blocked: [String] { didSet { save("blocked", blocked) } }
    @Published var shortcut: String { didSet { save("shortcut", shortcut) } }
    @Published var talkKey: TalkKey { didSet { store.set(talkKey.saved, forKey: "talkKey") } }
    /// A new talk key is being pressed, so the old one must not react.
    @Published var choosingTalkKey = false
    @Published var talkKeyTaken = false
    @Published var corner: String { didSet { store.set(corner, forKey: "corner") } }
    /// Writes conversations down so they can be looked back on. On unless switched off.
    @Published var journal: Bool { didSet { store.set(journal, forKey: "journal") } }
    /// The panel shrinks to a small handle when it is not being used.
    /// What is heard is written beside the drop that is listening.
    @Published var showsWords: Bool { didSet { store.set(showsWords, forKey: "showsWords") } }
    /// The chat may look things up on the web.
    @Published var web: Bool { didSet { store.set(web, forKey: "web") } }
    @Published var tucks: Bool { didSet { store.set(tucks, forKey: "tucks") } }
    @Published var introduced: Bool { didSet { store.set(introduced, forKey: "introduced") } }

    init() {
        let s = UserDefaults.standard
        provider = s.string(forKey: "provider").flatMap(ProviderKind.init) ?? Settings.firstAvailable()
        models = s.dictionary(forKey: "models") as? [String: String] ?? [:]
        urls = s.dictionary(forKey: "urls") as? [String: String] ?? [:]
        fast = s.bool(forKey: "fast")
        speed = s.string(forKey: "speed").flatMap(ActionSpeed.init) ?? .balanced
        pictures = s.string(forKey: "pictures").flatMap(PictureMode.init) ?? .automatic
        guide = s.bool(forKey: "guide")
        speak = s.bool(forKey: "speak")
        confirmAll = s.bool(forKey: "confirmAll")
        instructions = s.string(forKey: "instructions") ?? ""
        memory = s.stringArray(forKey: "memory") ?? []
        blocked = s.stringArray(forKey: "blocked") ?? []
        shortcut = s.string(forKey: "shortcut") ?? "⌃Space"
        talkKey = s.string(forKey: "talkKey").flatMap(TalkKey.init(saved:)) ?? .rightCommand
        corner = s.string(forKey: "corner") ?? "center"
        journal = s.object(forKey: "journal") as? Bool ?? true
        showsWords = s.object(forKey: "showsWords") as? Bool ?? true
        web = s.object(forKey: "web") as? Bool ?? true
        tucks = s.object(forKey: "tucks") as? Bool ?? true
        introduced = s.bool(forKey: "introduced")
    }

    private func save(_ key: String, _ value: Any) { store.set(value, forKey: key); onChange?() }

    private static func firstAvailable() -> ProviderKind {
        if ToolLocator.claude() != nil { return .claudeSubscription }
        if ToolLocator.codex() != nil { return .chatgptSubscription }
        return .ollama
    }

    func config(_ kind: ProviderKind? = nil) -> ProviderConfig {
        let k = kind ?? provider
        return ProviderConfig(kind: k, model: models[k.rawValue] ?? "", baseURL: urls[k.rawValue] ?? "",
                              key: k.needsKey || k == .local ? Keychain.read(k.rawValue) : "", fast: fast)
    }

    /// What each provider offers, fetched when it is first chosen.
    @Published var catalog: [String: [String]] = [:]

    func loadCatalog() async throws {
        let kind = provider
        catalog[kind.rawValue] = try await ModelCatalog.list(config())
    }

    /// What "Default" means for the current provider.
    var defaultModelName: String {
        if provider == .chatgptSubscription { return CodexProvider.quickest(catalog[provider.rawValue] ?? []) ?? "" }
        return provider.defaultModel
    }

    var model: String {
        get { models[provider.rawValue] ?? "" }
        set { models[provider.rawValue] = newValue }
    }

    /// What the current provider offers, the default first. Its id is empty.
    var modelChoices: [(id: String, title: String)] {
        let offered = catalog[provider.rawValue] ?? [], usual = defaultModelName
        var out = [("", usual.isEmpty ? "Choose a model" : "Default: \(Settings.name(usual))")]
        if !model.isEmpty, !offered.contains(model) { out.append((model, model)) }
        return out + offered.map { ($0, Settings.name($0)) }
    }

    static func name(_ model: String) -> String {
        ["haiku": "Haiku (quickest)", "sonnet": "Sonnet", "opus": "Opus (most capable)"][model] ?? model
    }

    // Teaching is a per-turn choice so switching modes keeps the current conversation.
    var systemPrompt: String { Prompt.system(instructions: instructions, memory: memory, guide: false) }
}

enum Keychain {
    private static var cache: [String: String] = [:]
    private static func query(_ name: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "app.tandem.mac", kSecAttrAccount as String: name]
    }

    static func read(_ name: String) -> String {
        if let v = cache[name] { return v }
        var q = query(name)
        q[kSecReturnData as String] = true
        var out: CFTypeRef?
        let ok = SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess
        let value = ok ? (out as? Data).flatMap { String(data: $0, encoding: .utf8) } ?? "" : ""
        cache[name] = value
        return value
    }

    static func write(_ name: String, _ value: String) {
        cache[name] = value
        SecItemDelete(query(name) as CFDictionary)
        guard !value.isEmpty else { return }
        var q = query(name)
        q[kSecValueData as String] = Data(value.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }
}

/// A system-wide shortcut. Needs no permission, and the key does nothing else while it is taken.
final class HotKey {
    private static var count: UInt32 = 0
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let id: UInt32
    var number: UInt32 { id }
    private let action: () -> Void
    private let released: (() -> Void)?

    convenience init(_ s: Shortcut, action: @escaping () -> Void) { self.init(key: s.key, modifiers: s.modifiers, action: action)! }

    /// Nil when the key is already taken.
    convenience init?(_ k: TalkKey, pressed: @escaping () -> Void, released: @escaping () -> Void) {
        let m = k.modifiers
        self.init(key: Int(k.code), modifiers: (m.contains(.maskCommand) ? cmdKey : 0) | (m.contains(.maskControl) ? controlKey : 0)
            | (m.contains(.maskAlternate) ? optionKey : 0) | (m.contains(.maskShift) ? shiftKey : 0), action: pressed, released: released)
    }

    private init?(key: Int, modifiers: Int, action: @escaping () -> Void, released: (() -> Void)? = nil) {
        Self.count += 1
        id = Self.count
        self.action = action
        self.released = released
        var specs = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                     EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
        InstallEventHandler(GetApplicationEventTarget(), { _, event, me in
            let hot = Unmanaged<HotKey>.fromOpaque(me!).takeUnretainedValue()
            var which = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &which)
            // Every shortcut's handler sees every shortcut.
            guard which.id == hot.id else { return OSStatus(eventNotHandledErr) }
            let down = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            DispatchQueue.main.async { if down { hot.action() } else { hot.released?() } }
            return noErr
        }, 2, &specs, Unmanaged.passUnretained(self).toOpaque(), &handler)
        let status = RegisterEventHotKey(UInt32(key), UInt32(modifiers), EventHotKeyID(signature: 0x54414E44, id: id),
                                         GetApplicationEventTarget(), 0, &ref)
        if released != nil, status != noErr { return nil }
    }

    deinit {
        if let ref { UnregisterEventHotKey(ref) }
        if let handler { RemoveEventHandler(handler) }
    }
}
