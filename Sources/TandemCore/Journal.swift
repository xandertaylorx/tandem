import Foundation

/// A readable record of every conversation, kept as Markdown on this Mac: one file a day, and one with everything.
/// Each line is written as it happens, so a crash still leaves the story up to that point.
public final class Journal: @unchecked Sendable {
    public static let master = "All conversations.md"
    public let folder: URL
    private let queue = DispatchQueue(label: "tandem.journal", qos: .utility)
    // Only touched on the queue.
    private var began = Date()
    private var open = false

    public init(folder: URL) { self.folder = folder }

    public static var standard: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Tandem/Feedback", isDirectory: true)
    }

    public func begin(_ request: String, about: String, at now: Date = Date()) {
        queue.async { [self] in
            began = now
            open = true
            let title = request.split(whereSeparator: \.isNewline).joined(separator: " ")
            write("\n## \(Self.stamp("yyyy-MM-dd HH:mm:ss", now)) · \(title)\n\n\(about)\n\n", now)
        }
    }

    public func add(_ kind: String, _ text: String = "", at now: Date = Date()) {
        queue.async { [self] in
            // Something said outside a request still needs a heading to sit under.
            if !open { began = now; open = true; write("\n## \(Self.stamp("yyyy-MM-dd HH:mm:ss", now)) · \(kind)\n\n", now) }
            let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let when = String(format: "%.1f s", max(0, now.timeIntervalSince(began)))
            var line = "- \(when) **\(kind)**"
            if body.contains(where: \.isNewline) {
                // Longer than any run of backticks inside, so the text cannot close its own block.
                let fence = String(repeating: "`", count: max(3, (body.split { $0 != "`" }.map(\.count).max() ?? 0) + 1))
                line += "\n" + ([fence] + body.components(separatedBy: .newlines) + [fence]).map { "  " + $0 }.joined(separator: "\n")
            } else if !body.isEmpty { line += " " + body }
            write(line + "\n", now)
        }
    }

    /// The day files, newest first, after the one with everything.
    public func files() -> [String] {
        queue.sync {
            let all = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasSuffix(".md") }
            return all.filter { $0 == Self.master } + all.filter { $0 != Self.master }.sorted(by: >)
        }
    }

    /// The end of a file, starting at a whole line. The rest stays on disk.
    public func read(_ name: String, limit: Int = 300_000) -> String {
        queue.sync {
            guard let file = try? FileHandle(forReadingFrom: folder.appendingPathComponent(name)) else { return "" }
            defer { try? file.close() }
            let size = (try? file.seekToEnd()) ?? 0, start = size > UInt64(limit) ? size - UInt64(limit) : 0
            try? file.seek(toOffset: start)
            let text = String(decoding: (try? file.readToEnd()) ?? Data(), as: UTF8.self)
            guard start > 0, let cut = text.firstIndex(of: "\n") else { return text }
            return "(Earlier conversations are in the file.)\n" + text[cut...]
        }
    }

    public func clear() {
        queue.sync {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasSuffix(".md") {
                try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
            }
            open = false
        }
    }

    /// “Feedback, the bubble was in the way” is about Tandem, not a task. Returns what to write down.
    public static func feedback(in text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let bare = t.lowercased().replacingOccurrences(of: "’", with: "'").trimmingCharacters(in: .punctuationCharacters)
        if ["that was wrong", "that's wrong", "that was bad", "that was good", "that was right"].contains(bare) { return t }
        // Dictation leaves out the colon, so a few openings count without one.
        guard let match = t.range(of: #"^feedback(\s*[:,.\-–—]\s*|\s+(?=(the|it|it's|that|this|you|your|i|when|too|not)\b))"#, options: [.regularExpression, .caseInsensitive]) else { return nil }
        let rest = String(t[match.upperBound...])
        return rest.isEmpty ? nil : rest
    }

    private func write(_ text: String, _ now: Date) {
        let files = FileManager.default
        try? files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        for (name, title) in [(Self.stamp("yyyy-MM-dd", now) + ".md", "Tandem, " + Self.stamp("yyyy-MM-dd", now)), (Self.master, "Tandem, all conversations")] {
            let url = folder.appendingPathComponent(name)
            if !files.fileExists(atPath: url.path) {
                files.createFile(atPath: url.path, contents: Data("# \(title)\n".utf8), attributes: [.posixPermissions: 0o600])
            }
            guard let file = try? FileHandle(forWritingTo: url) else { continue }
            _ = try? file.seekToEnd()
            try? file.write(contentsOf: Data(text.utf8))
            try? file.close()
        }
    }

    private static func stamp(_ format: String, _ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = format
        return f.string(from: date)
    }
}
