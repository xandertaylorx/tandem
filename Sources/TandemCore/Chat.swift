import Foundation

/// One conversation in the chat window.
public struct Chat: Codable, Identifiable, Equatable, Sendable {
    public struct Message: Codable, Identifiable, Equatable, Sendable {
        public enum Role: String, Codable, Sendable { case user, assistant }
        public var id = UUID()
        public var role: Role
        public var text: String
        public var date = Date()
        /// Which model answered.
        public var model: String?
        /// What went wrong, if the answer did not arrive whole.
        public var problem: String?
        public var stopped: Bool?
        /// Words and what was done between them, in order. Only there when something was done.
        public var parts: [Part]?
        /// The user put the files back.
        public var undone: Bool?
        /// Pictures and documents that came with it.
        public var files: [Attachment]?
        public init(role: Role, text: String, model: String? = nil, problem: String? = nil, stopped: Bool? = nil) {
            self.role = role; self.text = text; self.model = model; self.problem = problem; self.stopped = stopped
        }
    }

    public struct Part: Codable, Equatable, Identifiable, Sendable {
        public var id = UUID()
        public var text: String?
        public var step: Step?
        public init(text: String) { self.text = text }
        public init(step: Step) { self.step = step }
    }

    public var id = UUID()
    public var title = ""
    /// The folder being worked in.
    public var folder: String?
    /// Files in it may be changed without asking each time. Commands are still asked about.
    public var editsFreely: Bool?
    public var updated = Date()
    /// Kept at the top of the list.
    public var pinned: Bool?
    /// Written while it was still answering, and sent one after another.
    public var waiting: [Message]?
    public var messages: [Message] = []
    public init() {}

    /// The start of the first message, cut between words.
    public static func title(for text: String) -> String {
        let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard line.count > 42 else { return line }
        let cut = String(line.prefix(42))
        return (cut.lastIndex(of: " ").map { String(cut[..<$0]) } ?? cut) + "…"
    }

    /// The new message on its own, or after what was said before when the model has not seen it: another model was chosen,
    /// or the chat was opened again later.
    public static func request(_ text: String, after earlier: [Message], folder: String? = nil, limit: Int = 60_000) -> String {
        let place = folder.map { $0 + "\n\n" } ?? ""
        var kept: [String] = [], room = limit
        for m in earlier.reversed() where !m.text.isEmpty || m.parts != nil {
            let line = (m.role == .user ? "User: " : "You: ") + told(m)
            if line.count > room { break }
            room -= line.count
            kept.append(line)
        }
        guard !kept.isEmpty else { return place + text }
        return place + "The conversation so far:\n\n" + kept.reversed().joined(separator: "\n\n") + "\n\nThe user’s new message, to answer now:\n\n" + text
    }

    /// A message as a model that was not there is told of it: the words, and what was done, without all that came back.
    private static func told(_ m: Message) -> String {
        guard let parts = m.parts else { return m.text }
        let after = m.undone == true ? "\n[The user then undid these changes to the files.]" : ""
        return parts.compactMap { p in
            if let t = p.text { return t }
            guard let s = p.step else { return nil }
            let how = s.state == .done ? "" : s.state == .denied ? ", which the user did not allow" : ", which failed"
            return "[\(s.kind.rawValue): \(s.about.prefix(200))\(how)]"
        }.joined(separator: "\n") + after
    }

    public static func system(instructions: String, memory: [String], web: String? = nil, mac: Bool = false, now: Date = Date()) -> String {
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "EEEE d MMMM yyyy"
        let blind = web == nil ? "You cannot see the screen or browse the web from here" : "You cannot see the screen from here"
        let reach = mac ? blind + ", so never say you did." : blind + ", or use other apps, so never say you did. For that, tell the user to ask Tandem’s bar at the top of the screen."
        var out = """
        You are the chat in Tandem, a Mac app. Talk like a clever friend: warm, direct, and as short as the question allows.
        Write in Markdown when it helps: lists, tables, and fenced code with its language. No headings on short answers.
        \(reach)
        Today is \(day.string(from: now)).

        \(Prompt.drawing)
        \(web.map { "\n" + $0 + "\n" } ?? "")
        \(mac ? Deed.mac + "\n\n" : "")\(Deed.guide)
        """
        let own = instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        if !own.isEmpty { out += "\n\nWhat the user asks of you:\n" + own }
        if !memory.isEmpty { out += "\n\nWhat the user has told you about themselves:\n" + memory.map { "- " + $0 }.joined(separator: "\n") }
        return out
    }

    /// The whole chat, to keep or to give to somebody.
    public var markdown: String {
        "# \(title)\n\n" + messages.map { m in
            let who = m.role == .user ? "You" : m.model.map { "Tandem (\($0))" } ?? "Tandem"
            let files = (m.files ?? []).map { "*Attached: \($0.name)*" }
            let done = (m.parts ?? []).compactMap(\.step).map { "- \($0.kind.rawValue): `\($0.about.replacingOccurrences(of: "\n", with: " "))`\($0.state == .done ? "" : " (\($0.state.rawValue))")" }
            return (["**\(who)**"] + files + (done.isEmpty ? [] : [done.joined(separator: "\n")]) + [m.text]).filter { !$0.isEmpty }.joined(separator: "\n\n")
        }.joined(separator: "\n\n---\n\n") + "\n"
    }

    /// Chats under the day they were last used, newest first.
    public static func grouped(_ chats: [Chat], now: Date = Date(), calendar: Calendar = .current) -> [(name: String, chats: [Chat])] {
        let today = calendar.startOfDay(for: now)
        var out: [(name: String, chats: [Chat])] = []
        let pinned = chats.filter { $0.pinned == true }.sorted { $0.updated > $1.updated }
        if !pinned.isEmpty { out.append(("Pinned", pinned)) }
        for chat in chats.filter({ $0.pinned != true }).sorted(by: { $0.updated > $1.updated }) {
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: chat.updated), to: today).day ?? 0
            let name = days <= 0 ? "Today" : days == 1 ? "Yesterday" : days < 7 ? "This week" : "Earlier"
            if out.last?.name == name { out[out.count - 1].chats.append(chat) } else { out.append((name, [chat])) }
        }
        return out
    }
}

/// Keeps each chat in a file of its own on this Mac, readable only by its owner.
public struct ChatStore: Sendable {
    public let folder: URL
    public init(folder: URL) { self.folder = folder }

    public static var standard: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Tandem/Chats", isDirectory: true)
    }

    private func file(_ id: UUID) -> URL { folder.appendingPathComponent(id.uuidString + ".json") }

    public func load() -> [Chat] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.compactMap { url in
            (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(Chat.self, from: $0) }
        }.sorted { $0.updated > $1.updated }
    }

    public func save(_ chat: Chat) throws {
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let url = file(chat.id)
        try JSONEncoder().encode(chat).write(to: url, options: .atomic)
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    public func delete(_ id: UUID) throws { try FileManager.default.removeItem(at: file(id)) }
}
