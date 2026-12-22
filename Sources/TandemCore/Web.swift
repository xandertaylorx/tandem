import Foundation
import PDFKit

/// Looks things up. Searching goes through the service the user already has; pages are fetched from here.
public enum Web {
    public struct Link: Codable, Equatable, Hashable, Sendable, Identifiable {
        public var title: String
        public var url: String
        public var id: String { url }
        public init(title: String, url: String) { self.title = title; self.url = url }
        public var host: String { Web.host(url) }
    }
    public struct Found: Sendable {
        public var text: String
        public var links: [Link]
    }

    /// Who does the searching. Others have no search of their own, so they look in Wikipedia.
    public static func engine(_ kind: ProviderKind) -> String {
        switch kind {
        case .claudeSubscription: return "your Claude subscription"
        case .chatgptSubscription: return "your ChatGPT subscription"
        case .anthropic: return "your Anthropic key"
        case .openai: return "your OpenAI key"
        case .ollama, .local, .compatible: return "Wikipedia"
        }
    }
    public static func onlyWikipedia(_ kind: ProviderKind) -> Bool { kind.isLocal || kind == .compatible }

    public static func search(_ words: String, with config: ProviderConfig) async throws -> Found {
        let q = String(words.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(300))
        let found: Found
        switch config.kind {
        case .claudeSubscription: found = try await claude(q)
        case .chatgptSubscription: found = try await chatgpt(q)
        case .anthropic, .openai: found = try await api(q, config)
        case .ollama, .local, .compatible: found = try await wikipedia(q)
        }
        try Task.checkCancellation()
        if found.links.isEmpty, found.text.isEmpty { throw ProviderError("Nothing was found.") }
        return found
    }

    /// What the model is told of a search.
    public static func told(_ f: Found, limit: Int = 7_000) -> String {
        let list = f.links.map { "- \($0.title) \($0.url)" }.joined(separator: "\n")
        return "Real results, fetched just now:\n" + String(((f.text.isEmpty ? "" : f.text + "\n\n") + "Pages found:\n" + list).prefix(limit))
            + "\n\nIf this does not settle the question, open the most promising page with <do-page> now, before you answer. Do not send the user to look for themselves. When you answer, link each fact as [Site name](address) with an address from above."
    }

    // MARK: Searching

    private static let ask = "Search the web once for what the user gives you. Then give the facts found that answer it, with their dates, in at most 150 words."

    private static func claude(_ q: String) async throws -> Found {
        guard let path = ToolLocator.claude() else { throw ProviderError("Claude Code is not installed.") }
        let p = try LineProcess(path: path, arguments: [
            "-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose", "--model", "haiku", "--effort", "low",
            "--tools", "WebSearch", "--allowedTools", "WebSearch", "--safe-mode", "--strict-mcp-config", "--no-session-persistence", "--system-prompt", ask,
        ], environment: ToolLocator.environment(removing: ["CLAUDE", "ANTHROPIC_"]))
        defer { p.stop() }
        p.send(["type": "user", "message": ["role": "user", "content": [["type": "text", "text": q]]]])
        return try await limited(p) {
            for await m in p.lines {
                // What was found is all that is wanted, so there is no waiting for the answer after it.
                if let f = fromClaude(m) { return f }
                if m["type"] as? String == "result" {
                    let said = m["result"] as? String ?? ""
                    throw ProviderError(m["is_error"] as? Bool == true ? ClaudeCodeProvider.explain(said) : "The search did not run.")
                }
            }
            throw ProviderError("The search took too long.")
        }
    }

    static func fromClaude(_ m: [String: Any]) -> Found? {
        guard m["type"] as? String == "user", let r = m["tool_use_result"] as? [String: Any], let results = r["results"] as? [Any] else { return nil }
        var f = Found(text: "", links: [])
        for one in results {
            if let t = one as? String { f.text += (f.text.isEmpty ? "" : "\n") + t.trimmingCharacters(in: .whitespacesAndNewlines) }
            if let d = one as? [String: Any] { f.links += links(d["content"]) }
        }
        f.links = tidy(f.links)
        return f
    }

    private static func chatgpt(_ q: String) async throws -> Found {
        let p = CodexProvider(model: "", fast: false, web: true)
        return try await withTaskCancellationHandler {
            let late = Task { try await Task.sleep(for: .seconds(40)); await p.shutdown() }
            defer { late.cancel(); Task { await p.shutdown() } }
            try await p.begin(system: ask)
            var out = ""
            for try await piece in try await p.stream(Turn(text: q)) { out += piece }
            return fromChatGPT(out)
        } onCancel: { Task { await p.shutdown() } }
    }

    static func fromChatGPT(_ json: String) -> Found {
        let all = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [[String: Any]] ?? []
        let notes: [String] = all.prefix(10).compactMap { r in
            guard let s = r["snippet"] as? String, let u = r["url"] as? String else { return nil }
            return "\(r["title"] as? String ?? host(u)) (\(host(u))): \(s)"
        }
        return Found(text: notes.joined(separator: "\n\n"), links: tidy(links(all)))
    }

    private static func api(_ q: String, _ c: ProviderConfig) async throws -> Found {
        let claude = c.kind == .anthropic
        guard let base = URL(string: c.baseURL) else { throw ProviderError("The server address is not valid.") }
        var r = URLRequest(url: base.appendingPathComponent(claude ? "messages" : "responses"), timeoutInterval: 45)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        HTTPProvider.authorize(&r, c)
        var body: [String: Any] = ["model": c.model]
        if claude {
            body["max_tokens"] = 1_500
            body["system"] = ask
            body["messages"] = [["role": "user", "content": q]]
            body["tools"] = [["type": "web_search_20250305", "name": "web_search", "max_uses": 1]]
        } else {
            body["instructions"] = ask
            body["input"] = q
            body["tools"] = [["type": "web_search"]]
        }
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: r)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw ProviderError(HTTPProvider.explain(status, HTTPProvider.errorMessage(data) ?? "The search failed with status \(status).", c)) }
        return fromAPI(data)
    }

    static func fromAPI(_ data: Data) -> Found {
        let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        var f = Found(text: "", links: [])
        // Anthropic answers with blocks; OpenAI puts the same kind of blocks inside messages.
        var blocks = o["content"] as? [[String: Any]] ?? []
        for item in o["output"] as? [[String: Any]] ?? [] { blocks += item["content"] as? [[String: Any]] ?? [] }
        for b in blocks {
            if let t = b["text"] as? String { f.text += t }
            f.links += links(b["annotations"]) + links(b["citations"])
            if b["type"] as? String == "web_search_tool_result" { f.links += links(b["content"]) }
        }
        f.links = tidy(f.links)
        return f
    }

    private static func wikipedia(_ q: String) async throws -> Found {
        var c = URLComponents(string: "https://en.wikipedia.org/w/api.php")!
        let ask = ["action": "query", "generator": "search", "gsrsearch": q, "gsrlimit": "5", "prop": "extracts|info", "exintro": "1", "explaintext": "1",
                   "exchars": "900", "exlimit": "5", "inprop": "url", "format": "json", "formatversion": "2"]
        c.queryItems = ask.map { URLQueryItem(name: $0.key, value: $0.value) }
        var r = URLRequest(url: c.url!, timeoutInterval: 15)
        r.setValue(agent, forHTTPHeaderField: "User-Agent")
        let (data, _) = try await URLSession.shared.data(for: r)
        return fromWikipedia(data)
    }

    static func fromWikipedia(_ data: Data) -> Found {
        let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let pages = ((o?["query"] as? [String: Any])?["pages"] as? [[String: Any]] ?? []).sorted { ($0["index"] as? Int ?? 0) < ($1["index"] as? Int ?? 0) }
        let text = pages.compactMap { p in (p["extract"] as? String).map { "\(p["title"] as? String ?? ""): \($0)" } }.joined(separator: "\n\n")
        return Found(text: text, links: pages.compactMap { p in (p["fullurl"] as? String).map { Link(title: p["title"] as? String ?? $0, url: $0) } })
    }

    /// Stops the program when it takes too long or is no longer wanted, which ends its lines.
    private static func limited(_ p: LineProcess, _ work: () async throws -> Found) async throws -> Found {
        let late = Task { try await Task.sleep(for: .seconds(40)); p.stop() }
        defer { late.cancel() }
        return try await withTaskCancellationHandler { try await work() } onCancel: { p.stop() }
    }

    private static func links(_ any: Any?) -> [Link] {
        (any as? [[String: Any]] ?? []).compactMap { d in
            guard let u = d["url"] as? String, u.hasPrefix("http") else { return nil }
            let t = (d["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return Link(title: t.isEmpty ? host(u) : t, url: untracked(u))
        }
    }

    /// Each page once, and not a whole list from one site.
    static func tidy(_ all: [Link]) -> [Link] {
        var seen = Set<String>(), sites: [String: Int] = [:]
        return Array(all.filter { l in
            guard seen.insert(plain(l.url)).inserted, sites[l.host, default: 0] < 3 else { return false }
            sites[l.host, default: 0] += 1
            return true
        }.prefix(10))
    }

    // MARK: Addresses

    public static func host(_ url: String) -> String {
        let h = URLComponents(string: url)?.host?.lowercased() ?? url
        return h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
    }

    /// The same page, however it was written.
    public static func plain(_ url: String) -> String {
        var u = Substring(url.split(separator: "#", maxSplits: 1).first ?? "")
        for start in ["https://", "http://"] where u.lowercased().hasPrefix(start) { u = u.dropFirst(start.count) }
        if u.lowercased().hasPrefix("www.") { u = u.dropFirst(4) }
        while u.hasSuffix("/") { u = u.dropLast() }
        return String(u)
    }

    /// Whether two addresses lead to the same page, leaving out what comes after a question mark.
    public static func same(_ a: String, _ b: String) -> Bool {
        func bare(_ u: String) -> String { let p = plain(u).prefix { $0 != "?" }; return p.hasSuffix("/") ? String(p.dropLast()) : String(p) }
        return bare(a) == bare(b)
    }

    /// Leaves out what only tells a site where you came from.
    static func untracked(_ url: String) -> String {
        guard url.contains("?"), var c = URLComponents(string: url), let all = c.percentEncodedQueryItems else { return url }
        let kept = all.filter { q in !["utm_", "trk", "fbclid", "gclid", "ref_src"].contains { q.name.hasPrefix($0) } }
        c.percentEncodedQueryItems = kept.isEmpty ? nil : kept
        return c.string ?? url
    }

    /// A link in a reply. Its address may have brackets of its own, as many in Wikipedia do.
    private static let link = #"\[([^\]\n]+)\]\((https?://(?:[^()\s]|\([^()\s]*\))+)\)"#

    /// Links to pages that never came back are left as words, because the model made the address up.
    public static func withoutInvented(_ reply: String, known: [String]) -> String {
        guard let r = try? NSRegularExpression(pattern: link) else { return reply }
        var out = reply
        for m in r.matches(in: reply, range: NSRange(reply.startIndex..., in: reply)).reversed() {
            guard let whole = Range(m.range, in: reply), let t = Range(m.range(at: 1), in: reply), let u = Range(m.range(at: 2), in: reply) else { continue }
            if !known.contains(where: { same($0, String(reply[u])) }) { out.replaceSubrange(whole, with: reply[t]) }
        }
        return out
    }

    /// Addresses written in some text.
    public static func addresses(in text: String) -> [String] {
        guard let d = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return [] }
        return d.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { $0.url?.absoluteString }.filter { $0.hasPrefix("http") }
    }

    /// Web pages named in a reply, in the order they come.
    public static func cited(in reply: String) -> [Link] {
        guard let r = try? NSRegularExpression(pattern: link) else { return [] }
        var seen = Set<String>()
        return r.matches(in: reply, range: NSRange(reply.startIndex..., in: reply)).compactMap { m -> Link? in
            guard let t = Range(m.range(at: 1), in: reply), let u = Range(m.range(at: 2), in: reply) else { return nil }
            return Link(title: String(reply[t]), url: String(reply[u]))
        }.filter { seen.insert(plain($0.url)).inserted }
    }

    /// Only the public web. Nothing on this Mac or the network it is on may be reached from a reply.
    static func checked(_ address: String) throws -> URL {
        let full = address.contains("://") ? address : "https://" + address
        guard var c = URLComponents(string: full), ["http", "https"].contains(c.scheme?.lowercased() ?? ""), let h = c.host?.lowercased(), !h.isEmpty,
              c.user == nil, c.password == nil, c.port == nil || c.port == 443 || c.port == 80 else { throw ProviderError("That is not a web address that can be opened.") }
        guard h.contains("."), !h.hasSuffix(".local"), !h.hasSuffix(".internal"), !h.hasSuffix(".localhost"), !h.hasSuffix(".") else { throw ProviderError("Only pages on the public web can be opened.") }
        c.scheme = "https"
        c.port = nil
        guard let url = c.url else { throw ProviderError("That is not a web address that can be opened.") }
        return url
    }

    static func isPublic(_ host: String) -> Bool {
        var hints = addrinfo(), list: UnsafeMutablePointer<addrinfo>?
        hints.ai_socktype = SOCK_STREAM
        guard getaddrinfo(host, nil, &hints, &list) == 0 else { return false }
        defer { freeaddrinfo(list) }
        var next = list, any = false
        while let a = next {
            if a.pointee.ai_family == AF_INET {
                let ip = a.pointee.ai_addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
                if !isPublic(ip) { return false }
            } else if a.pointee.ai_family == AF_INET6 {
                let b = a.pointee.ai_addr.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { withUnsafeBytes(of: $0.pointee.sin6_addr) { Array($0) } }
                if !isPublic(b) { return false }
            }
            any = true
            next = a.pointee.ai_next
        }
        return any
    }

    static func isPublic(_ ip: UInt32) -> Bool {
        let a = ip >> 24, b = ip >> 16 & 255
        if a == 0 || a == 10 || a == 127 || a >= 224 { return false }
        if a == 169 && b == 254 { return false }
        if a == 172 && (16...31).contains(b) { return false }
        if a == 192 && b == 168 { return false }
        return !(a == 100 && (64...127).contains(b))
    }

    static func isPublic(_ b: [UInt8]) -> Bool {
        // An older address carried inside a newer one.
        let mapped = b[0..<10].allSatisfy { $0 == 0 } && b[10] == 255 && b[11] == 255, translated = Array(b[0..<4]) == [0, 0x64, 0xff, 0x9b]
        if mapped || translated { return isPublic(b[12...15].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }) }
        return b[0] & 0xe0 == 0x20
    }

    // MARK: Reading

    static let agent = "Tandem (open-source Mac app; opens pages its user asks about)"

    /// Follows a page that has moved, but only to another public one.
    private final class Guard: NSObject, URLSessionTaskDelegate {
        func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse, newRequest: URLRequest) async -> URLRequest? {
            guard let u = newRequest.url, let safe = try? Web.checked(u.absoluteString), let h = safe.host, Web.isPublic(h) else { return nil }
            var next = newRequest
            next.url = safe
            return next
        }
    }

    public struct Page: Sendable { public var title: String; public var text: String }

    public static func read(_ address: String, limit: Int = 16_000) async throws -> Page {
        let url = try checked(address)
        guard isPublic(url.host ?? "") else { throw ProviderError("That site could not be found on the public web.") }
        let c = URLSessionConfiguration.ephemeral
        c.httpShouldSetCookies = false
        c.timeoutIntervalForResource = 25
        let session = URLSession(configuration: c)
        defer { session.invalidateAndCancel() }
        var r = URLRequest(url: url, timeoutInterval: 15)
        r.setValue(agent, forHTTPHeaderField: "User-Agent")
        r.setValue("text/html,application/xhtml+xml,application/pdf,text/plain;q=0.9,*/*;q=0.5", forHTTPHeaderField: "Accept")
        let (bytes, response) = try await session.bytes(for: r, delegate: Guard())
        let http = response as? HTTPURLResponse, status = http?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw ProviderError(status == 403 || status == 401 || status == 429 ? "The site does not let apps read this page." : "The site answered with status \(status).") }
        var data = Data()
        data.reserveCapacity(400_000)
        for try await b in bytes { data.append(b); if data.count >= 4_000_000 { break } }
        let kind = http?.mimeType?.lowercased() ?? ""
        var page: Page
        if kind.contains("pdf") {
            guard let d = PDFDocument(data: data), let t = d.string else { throw ProviderError("That document could not be read.") }
            page = Page(title: url.lastPathComponent, text: t)
        } else if kind.isEmpty || kind.hasPrefix("text/") || kind.contains("xml") || kind.contains("json") {
            var s = String(data: data, encoding: .utf8)
            if s == nil { s = String(data: data, encoding: .isoLatin1) }
            page = kind.contains("html") ? readable(s ?? "") : Page(title: "", text: s ?? "")
        } else { throw ProviderError("That is not a page with words in it.") }
        guard page.text.count > 40 else { throw ProviderError("The page has no words that can be read this way. It may need a browser.") }
        if page.text.count > limit { page.text = page.text.prefix(limit) + "\n[The page goes on.]" }
        if page.title.isEmpty { page.title = host(address) }
        return page
    }

    /// The words of a page, without its menus and machinery.
    static func readable(_ html: String) -> Page {
        func cut(_ s: String, _ pattern: String, _ with: String) -> String {
            guard let r = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else { return s }
            return r.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: with)
        }
        func inside(_ s: String, _ tag: String) -> String? {
            guard let a = s.range(of: "<\(tag)\\b[^>]*>", options: [.regularExpression, .caseInsensitive]),
                  let b = s.range(of: "</\(tag)>", options: [.backwards, .caseInsensitive]), a.upperBound <= b.lowerBound else { return nil }
            return String(s[a.upperBound..<b.lowerBound])
        }
        func words(_ s: String) -> String {
            var t = cut(s, "\\s+", " ")
            t = cut(t, "<li\\b[^>]*>", "\n- ")
            t = cut(t, "</t[dh]>", " | ")
            t = cut(t, "<br\\b[^>]*>|</?(p|div|section|article|h[1-6]|ul|ol|li|tr|table|blockquote|pre|dt|dd|figure|figcaption)\\b[^>]*>", "\n")
            t = entities(cut(t, "<[^>]*>", ""))
            let lines = t.split(separator: "\n").map { $0.split(separator: " ").joined(separator: " ") }
            return lines.filter { !$0.isEmpty && $0 != "-" && $0 != "|" }.joined(separator: "\n")
        }
        var s = cut(html, "<!--.*?-->", "")
        let title = words((inside(String(s.prefix(200_000)), "title") ?? "").components(separatedBy: "</title>").first ?? "").replacingOccurrences(of: "\n", with: " ")
        for tag in ["script", "style", "noscript", "svg", "template", "head", "nav", "footer", "aside", "form", "iframe"] { s = cut(s, "<\(tag)\\b[^>]*>.*?</\(tag)>", " ") }
        for tag in ["article", "main"] { if let part = inside(s, tag) { let w = words(part); if w.count > 500 { return Page(title: title, text: w) } } }
        return Page(title: title, text: words(s))
    }

    private static let named = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "ndash": "–", "mdash": "—", "hellip": "…", "rsquo": "’", "lsquo": "‘", "rdquo": "”",
                                "ldquo": "“", "pound": "£", "euro": "€", "copy": "©", "deg": "°", "middot": "·", "bull": "•", "times": "×", "eacute": "é"]
    static func entities(_ s: String) -> String {
        guard s.contains("&") else { return s }
        var out = "", rest = Substring(s)
        while let a = rest.firstIndex(of: "&") {
            out += rest[..<a]
            let after = rest.index(after: a), name = rest[after...].prefix(10).prefix { $0 != ";" }
            if name.endIndex < rest.endIndex, rest[name.endIndex] == ";" {
                var found = named[String(name)]
                if name.hasPrefix("#") {
                    let n = name.dropFirst(), code = n.lowercased().hasPrefix("x") ? UInt32(n.dropFirst(), radix: 16) : UInt32(n)
                    found = code.flatMap(Unicode.Scalar.init).map { String(Character($0)) }
                }
                if let found { out += found; rest = rest[rest.index(after: name.endIndex)...]; continue }
            }
            out += "&"
            rest = rest[after...]
        }
        return out + rest
    }
}
