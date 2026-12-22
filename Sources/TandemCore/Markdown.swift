import Foundation

/// Splits a reply into the pieces the chat window draws. Works on half a reply too, so it can be used while one arrives.
public enum Markdown {
    public enum Block: Equatable, Sendable {
        case heading(Int, String)
        case text(String)
        /// How far in, what stands in front, and the words.
        case item(Int, String, String)
        case code(String, String)
        case quote(String)
        case table([[String]])
        case rule
    }

    public static func parse(_ source: String) -> [Block] {
        let lines = source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var out: [Block] = [], words: [String] = [], i = 0
        func flush() {
            if !words.isEmpty { out.append(.text(words.joined(separator: "\n"))) }
            words = []
        }
        while i < lines.count {
            let raw = lines[i], line = raw.trimmingCharacters(in: .whitespaces)
            i += 1
            if line.hasPrefix("```") || line.hasPrefix("~~~") {
                flush()
                let mark = line.prefix { $0 == line.first }
                let indent = raw.prefix { $0 == " " }.count
                var code: [String] = []
                while i < lines.count {
                    let next = lines[i].trimmingCharacters(in: .whitespaces)
                    i += 1
                    if next.hasPrefix(mark), next.allSatisfy({ $0 == mark.first }) { break }
                    code.append(String(lines[i - 1].dropFirst(min(indent, lines[i - 1].prefix { $0 == " " }.count))))
                }
                out.append(.code(line.dropFirst(mark.count).trimmingCharacters(in: .whitespaces), code.joined(separator: "\n")))
            } else if line.isEmpty {
                flush()
            } else if let h = heading(line) {
                flush(); out.append(h)
            } else if line.count >= 3, Set(line).count == 1, "-*_".contains(line.first!) {
                flush(); out.append(.rule)
            } else if line.hasPrefix(">") {
                flush()
                let said = line.dropFirst().trimmingCharacters(in: .whitespaces)
                if case .quote(let before) = out.last, i >= 2, lines[i - 2].trimmingCharacters(in: .whitespaces).hasPrefix(">") {
                    out[out.count - 1] = .quote(before + "\n" + said)
                } else { out.append(.quote(said)) }
            } else if line.hasPrefix("|"), i < lines.count, divides(lines[i]) {
                flush()
                var rows = [cells(line)]
                i += 1
                while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("|") { rows.append(cells(lines[i])); i += 1 }
                let wide = rows[0].count
                out.append(.table(rows.map { Array(($0 + Array(repeating: "", count: wide)).prefix(wide)) }))
            } else if let (mark, rest) = item(line) {
                flush()
                out.append(.item(min(4, raw.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) } / 2), mark, rest))
            } else if words.isEmpty, raw.hasPrefix("  "), case .item(let d, let m, let t) = out.last, i >= 2, !lines[i - 2].trimmingCharacters(in: .whitespaces).isEmpty {
                // The rest of a list item, on a line of its own.
                out[out.count - 1] = .item(d, m, t + "\n" + line)
            } else { words.append(line) }
        }
        flush()
        return out
    }

    /// Closes emphasis that has only been opened so far, so no stray marks flash by.
    public static func tidy(_ text: String) -> String {
        var t = halfLink(text)
        while let l = t.last, "*`_".contains(l), t.dropLast().last.map({ $0 == " " || $0 == "\n" || "*`_".contains($0) }) ?? true { t.removeLast() }
        if t.filter({ $0 == "`" }).count % 2 == 1 { return t + "`" }
        if t.components(separatedBy: "**").count % 2 == 0 { t += t.hasSuffix("*") && !t.hasSuffix("**") ? "*" : "**" }
        return t
    }

    /// A link that is still being written shows only its words.
    private static func halfLink(_ t: String) -> String {
        guard let open = t.lastIndex(of: "["), !t[open...].contains("\n") else { return t }
        let rest = t[t.index(after: open)...]
        guard let close = rest.range(of: "]") else { return String(t[..<open]) + rest }
        let after = rest[close.upperBound...]
        return after.isEmpty || after.hasPrefix("(") && !after.contains(")") ? String(t[..<open]) + rest[..<close.lowerBound] : t
    }

    private static func heading(_ line: String) -> Block? {
        let level = line.prefix { $0 == "#" }.count
        guard (1...6).contains(level), line.dropFirst(level).first == " " else { return nil }
        return .heading(level, line.dropFirst(level).trimmingCharacters(in: .whitespaces))
    }

    private static func item(_ line: String) -> (String, String)? {
        if let f = line.first, "-*+•".contains(f), line.dropFirst().first == " " {
            return ("•", line.dropFirst(2).trimmingCharacters(in: .whitespaces))
        }
        let digits = line.prefix { $0.isASCII && $0.isNumber }
        guard (1...3).contains(digits.count) else { return nil }
        let rest = line.dropFirst(digits.count)
        guard rest.hasPrefix(". ") || rest.hasPrefix(") ") else { return nil }
        return (digits + ".", rest.dropFirst(2).trimmingCharacters(in: .whitespaces))
    }

    private static func divides(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        return t.hasPrefix("|") && t.contains("-") && t.allSatisfy { "|-: ".contains($0) }
    }

    private static func cells(_ line: String) -> [String] {
        var t = line.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("|") { t.removeFirst() }
        if t.hasSuffix("|"), !t.hasSuffix("\\|") { t.removeLast() }
        return t.replacingOccurrences(of: "\\|", with: "\u{1}").components(separatedBy: "|")
            .map { $0.replacingOccurrences(of: "\u{1}", with: "|").trimmingCharacters(in: .whitespaces) }
    }
}
