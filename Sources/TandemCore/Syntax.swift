import Foundation

/// Finds the words, names and strings in code, so they can be coloured. It reads the code once, in one go, and never fails:
/// what it does not know stays plain.
public enum Syntax {
    public enum Kind: Sendable { case plain, comment, string, keyword, number, type, call }
    public struct Run: Equatable, Sendable {
        public var text: String
        public var kind: Kind
        public init(_ text: String, _ kind: Kind) { self.text = text; self.kind = kind }
    }

    private enum Family { case code, shell, css, markup, data, json, diff }
    private struct Language {
        let name: String
        var family = Family.code
        var words: Set<String> = []
        var slashes = true, hashes = false, dashes = false
        var triple = false, ticks = false, caseless = false
    }

    private static func set(_ s: String) -> Set<String> { Set(s.split(separator: " ").map(String.init)) }
    private static let common = "if else for while return break continue switch case default true false do in"
    private static let script = set(common + " const let var function class extends new this super import export from as async await yield try catch finally throw typeof instanceof of null undefined void delete static get set")
    private static let types = set("interface type enum implements private public protected readonly abstract declare namespace keyof infer satisfies string number boolean any unknown never")
    private static let clike = set(common + " int long short char float double void bool unsigned signed const static struct enum union typedef sizeof goto extern volatile inline NULL nullptr class public private protected virtual override new delete this namespace using template typename try catch throw auto constexpr operator friend explicit noexcept import")

    private static let all: [String: Language] = {
        var d: [String: Language] = [:]
        func add(_ keys: String, _ l: Language) { for k in keys.split(separator: " ") { d[String(k)] = l } }
        add("swift", Language(name: "Swift", words: set(common + " let var func struct class enum protocol extension import guard self Self super init deinit nil throw throws rethrows try catch async await actor static private fileprivate internal public open override final lazy weak unowned mutating inout where as is some any associatedtype typealias defer repeat fallthrough subscript get set willSet didSet indirect convenience required nonisolated"), triple: true))
        add("js javascript mjs cjs jsx", Language(name: "JavaScript", words: script, ticks: true))
        add("ts typescript tsx mts", Language(name: "TypeScript", words: script.union(types), ticks: true))
        add("py python python3", Language(name: "Python", words: set("if elif else for while return break continue in is not and or def class import from as with try except finally raise lambda yield async await pass del global nonlocal assert True False None self match case"), slashes: false, hashes: true, triple: true))
        add("java", Language(name: "Java", words: clike.union(set("final abstract interface extends implements package throws synchronized instanceof boolean byte null super var record sealed finally"))))
        add("kt kotlin kts", Language(name: "Kotlin", words: set(common + " val var fun class object interface data sealed enum companion package import when is as null this super override open abstract private public internal protected suspend lateinit by lazy try catch finally throw init constructor inline"), triple: true))
        add("c h", Language(name: "C", words: clike))
        add("cpp c++ cc hpp cxx", Language(name: "C++", words: clike))
        add("objc objective-c m mm", Language(name: "Objective-C", words: clike.union(set("id self nil YES NO instancetype nonatomic strong weak"))))
        add("cs csharp c#", Language(name: "C#", words: clike.union(set("string object var null async await foreach interface sealed abstract base get set record readonly internal decimal out ref params yield is as lock finally init partial"))))
        add("go golang", Language(name: "Go", words: set(common + " func var const type struct interface map chan go defer select range package import nil fallthrough goto int int64 string bool byte error float64 rune any"), ticks: true))
        add("rs rust", Language(name: "Rust", words: set(common + " fn let mut const static struct enum impl trait pub use mod crate self Self super match loop ref move async await dyn where as type unsafe extern i32 i64 u8 u32 u64 usize f32 f64 bool str")))
        add("rb ruby", Language(name: "Ruby", words: set("if elsif else unless while until for in do end def class module return break next redo begin rescue ensure raise yield self nil true false and or not then case when require require_relative attr_accessor attr_reader puts"), slashes: false, hashes: true))
        add("php", Language(name: "PHP", words: script.union(set("echo function public private protected namespace use foreach as fn match abstract interface trait implements null elseif array int string bool float")), hashes: true))
        add("dart", Language(name: "Dart", words: script.union(set("final late required int double String bool dynamic mixin with factory abstract implements library part on")), triple: true))
        add("lua", Language(name: "Lua", words: set("if then else elseif end for while do repeat until function local return break in and or not nil true false"), slashes: false, dashes: true))
        add("r", Language(name: "R", words: set("if else for while repeat function return break next in TRUE FALSE NULL NA library"), slashes: false, hashes: true))
        add("sql postgres postgresql mysql sqlite", Language(name: "SQL", words: set("select from where and or not in is null as join left right inner outer full on group by order having limit offset insert into values update set delete create table alter drop index view primary key foreign references unique default constraint distinct union all case when then else end exists between like ilike asc desc count sum avg min max with returning cascade if begin commit rollback int integer bigint text varchar char boolean date timestamp numeric serial uuid jsonb true false"), slashes: false, dashes: true, caseless: true))
        add("sh bash zsh shell console terminal fish", Language(name: "Shell", family: .shell, words: set("if then else elif fi for while until do done case esac in function return export local source set unset exit sudo true false"), slashes: false, hashes: true))
        add("dockerfile docker", Language(name: "Dockerfile", family: .shell, words: set("FROM RUN CMD COPY ADD ENV ARG WORKDIR EXPOSE ENTRYPOINT USER VOLUME LABEL HEALTHCHECK AS"), slashes: false, hashes: true))
        add("css", Language(name: "CSS", family: .css, slashes: false))
        add("scss sass less", Language(name: "SCSS", family: .css))
        add("html htm", Language(name: "HTML", family: .markup))
        add("xml svg plist xhtml", Language(name: "XML", family: .markup))
        add("vue svelte", Language(name: "Vue", family: .markup))
        add("json jsonc json5", Language(name: "JSON", family: .json, words: set("true false null")))
        add("yaml yml", Language(name: "YAML", family: .data, words: set("true false null yes no"), slashes: false, hashes: true))
        add("toml", Language(name: "TOML", family: .data, words: set("true false"), slashes: false, hashes: true, triple: true))
        add("ini conf env properties", Language(name: "Config", family: .data, words: set("true false"), slashes: false, hashes: true))
        add("diff patch", Language(name: "Diff", family: .diff))
        return d
    }()

    private static func key(_ tag: String) -> String { String(tag.lowercased().prefix { !$0.isWhitespace && $0 != "{" && $0 != ":" && $0 != "," }) }

    /// How a language is written above its code.
    public static func name(_ tag: String) -> String { let k = key(tag); return all[k]?.name ?? (["", "text", "txt", "plaintext", "plain"].contains(k) ? "Text" : k == "md" || k == "markdown" ? "Markdown" : tag) }
    /// The language of a file, by what its name ends with.
    public static func language(of path: String) -> String {
        let file = path.split(separator: "/").last.map(String.init) ?? path
        if file.lowercased() == "dockerfile" { return "dockerfile" }
        return file.contains(".") ? file.split(separator: ".").last.map(String.init) ?? "" : ""
    }

    public static func runs(_ code: String, _ language: String) -> [Run] {
        let bytes = Array(code.utf8)
        guard let l = all[key(language)], !bytes.isEmpty, bytes.count < 80_000 else { return code.isEmpty ? [] : [Run(code, .plain)] }
        var s = Scanner(bytes, l)
        switch l.family {
        case .diff: s.diff()
        case .markup: s.markup()
        default: s.code()
        }
        return s.finish()
    }

    /// Cuts coloured code after every so many lines. The line end at each cut is left out.
    public static func blocks(_ runs: [Run], lines: Int) -> [[Run]] {
        var out: [[Run]] = [[]], count = 0
        for r in runs {
            var part = ""
            for c in r.text {
                if c.isNewline { count += 1 }
                if c.isNewline, count == lines {
                    if !part.isEmpty { out[out.count - 1].append(Run(part, r.kind)) }
                    part = ""
                    count = 0
                    out.append([])
                } else { part.append(c) }
            }
            if !part.isEmpty { out[out.count - 1].append(Run(part, r.kind)) }
        }
        return out
    }

    private struct Scanner {
        let b: [UInt8], l: Language
        private var i = 0, plain = 0, out: [Run] = []
        init(_ b: [UInt8], _ l: Language) { self.b = b; self.l = l }

        private func at(_ k: Int) -> UInt8 { k < b.count && k >= 0 ? b[k] : 0 }
        private func starts(_ s: StaticString, _ k: Int) -> Bool {
            let n = s.utf8CodeUnitCount
            guard k + n <= b.count else { return false }
            for j in 0..<n where b[k + j] != s.utf8Start[j] { return false }
            return true
        }
        private static func letter(_ c: UInt8) -> Bool { c >= 65 && c <= 90 || c >= 97 && c <= 122 || c == 95 || c == 36 || c >= 128 }
        private static func digit(_ c: UInt8) -> Bool { c >= 48 && c <= 57 }
        private static func space(_ c: UInt8) -> Bool { c == 32 || c == 9 || c == 10 || c == 13 }
        private func text(_ a: Int, _ z: Int) -> String { String(decoding: b[a..<z], as: UTF8.self) }

        /// Everything since the last mark is plain; this much is not.
        private mutating func mark(_ from: Int, _ to: Int, _ k: Kind) {
            guard to > from else { return }
            if from > plain { put(plain, from, .plain) }
            put(from, to, k)
            plain = to
            i = to
        }
        private mutating func put(_ a: Int, _ z: Int, _ k: Kind) {
            if out.last?.kind == k { out[out.count - 1].text += text(a, z) } else { out.append(Run(text(a, z), k)) }
        }
        mutating func finish() -> [Run] { if plain < b.count { put(plain, b.count, .plain) }; plain = b.count; return out }

        private func lineEnd(_ from: Int) -> Int { var k = from; while k < b.count, b[k] != 10 { k += 1 }; return k }
        private func find(_ s: StaticString, _ from: Int) -> Int? { var k = from; while k < b.count { if starts(s, k) { return k }; k += 1 }; return nil }
        private func word(_ from: Int, dashes: Bool = false) -> Int { var k = from; while k < b.count, Self.letter(b[k]) || Self.digit(b[k]) || dashes && b[k] == 45 { k += 1 }; return k }
        private func skipSpaces(_ from: Int) -> Int { var k = from; while k < b.count, b[k] == 32 || b[k] == 9 { k += 1 }; return k }

        private func stringEnd(_ from: Int, lines: Bool) -> Int {
            let q = b[from]
            var k = from + 1
            while k < b.count {
                if b[k] == 92 { k += 2; continue }
                if b[k] == q { return k + 1 }
                if b[k] == 10, !lines { return k }
                k += 1
            }
            return b.count
        }

        mutating func diff() {
            while i < b.count {
                let end = min(b.count, lineEnd(i) + 1), c = b[i]
                if starts("@@", i) || starts("diff ", i) || starts("index ", i) || starts("+++", i) || starts("---", i) { mark(i, end, .comment) }
                else if c == 43 { mark(i, end, .string) } else if c == 45 { mark(i, end, .keyword) } else { i = end }
            }
        }

        mutating func markup() {
            while i < b.count {
                if starts("<!--", i) { mark(i, find("-->", i).map { $0 + 3 } ?? b.count, .comment); continue }
                guard b[i] == 60, Self.letter(at(i + 1)) || at(i + 1) == 47 || at(i + 1) == 33 || at(i + 1) == 63 else { i += 1; continue }
                let open = i, first = at(i + 1) == 47 || at(i + 1) == 33 || at(i + 1) == 63 ? i + 2 : i + 1
                var end = word(first, dashes: true)
                while at(end) == 58 { end = word(end + 1, dashes: true) }
                let name = text(first, end).lowercased(), closing = at(open + 1) == 47
                mark(open, end, .keyword)
                while i < b.count, b[i] != 62 {
                    if b[i] == 34 || b[i] == 39 { mark(i, stringEnd(i, lines: true), .string) }
                    else if Self.letter(b[i]) || b[i] == 64 || b[i] == 58 { var e = word(i + 1, dashes: true); while at(e) == 58 || at(e) == 46 { e = word(e + 1, dashes: true) }; mark(i, e, .type) }
                    else { i += 1 }
                }
                if i < b.count { mark(at(i - 1) == 47 && plain <= i - 1 ? i - 1 : i, i + 1, .keyword) }
                // Code of another kind inside the page.
                if !closing, name == "script" || name == "style", let stop = name == "script" ? find("</script", i) : find("</style", i), stop > i {
                    let from = i
                    for r in Syntax.runs(text(from, stop), name == "script" ? "js" : "css") { if out.last?.kind == r.kind { out[out.count - 1].text += r.text } else { out.append(r) } }
                    plain = stop
                    i = stop
                }
            }
        }

        mutating func code() {
            var depth = 0, fresh = true
            /// The next word begins a command, or a line.
            while i < b.count {
                let c = b[i]
                if c == 10 { fresh = true; i += 1; continue }
                if Self.space(c) { i += 1; continue }
                let first = fresh
                fresh = false
                // Comments
                if starts("/*", i), l.slashes || l.family == .css { mark(i, find("*/", i + 2).map { $0 + 2 } ?? b.count, .comment); continue }
                if l.slashes, starts("//", i), l.family != .css || at(i - 1) != 58 { mark(i, lineEnd(i), .comment); continue }
                if l.dashes, starts("--", i) { mark(i, lineEnd(i), .comment); continue }
                if l.hashes, c == 35, i == 0 || Self.space(b[i - 1]) || l.family == .code { mark(i, lineEnd(i), .comment); continue }
                // Strings
                if l.triple, starts("\"\"\"", i) { mark(i, find("\"\"\"", i + 3).map { $0 + 3 } ?? b.count, .string); continue }
                if l.triple, starts("'''", i) { mark(i, find("'''", i + 3).map { $0 + 3 } ?? b.count, .string); continue }
                if c == 34 || c == 39 || c == 96 && l.ticks {
                    if c == 39, l.name == "Rust", at(i + 2) != 39, at(i + 1) != 92 { i += 1; continue }
                    // An apostrophe in plain words is not the start of a string.
                    if c == 39, l.family == .data, i > 0, Self.letter(b[i - 1]) { i += 1; continue }
                    let end = stringEnd(i, lines: c == 96 || l.family == .shell)
                    let isKey = (l.family == .json || l.family == .data) && at(skipSpaces(end)) == 58
                    mark(i, end, isKey ? .type : .string)
                    continue
                }
                if l.family == .data, first {
                    var k = i
                    if starts("- ", k) { k = skipSpaces(k + 1) }
                    if c == 91 { mark(i, lineEnd(i), .keyword); continue }
                    let from = k
                    while k < b.count, Self.letter(b[k]) || Self.digit(b[k]) || b[k] == 45 || b[k] == 46 { k += 1 }
                    let sign = at(skipSpaces(k))
                    if k > from, sign == 58 || sign == 61 { mark(from, k, .type); continue }
                }
                if l.family == .shell {
                    if c == 36 {
                        if at(i + 1) == 123, let e = find("}", i) { mark(i, e + 1, .type); continue }
                        if at(i + 1) == 40 { i += 2; fresh = true; continue }
                        // The dollar of a prompt.
                        if first, at(i + 1) == 32 { mark(i, i + 1, .comment); fresh = true; continue }
                        let e = word(i + 1)
                        if e > i + 1 { mark(i, e, .type) } else { i += 1 }
                        continue
                    }
                    if c == 45, i > 0, Self.space(b[i - 1]) { mark(i, word(i, dashes: true), .number); continue }
                    if c == 124 || c == 59 || c == 38 || c == 40 { fresh = true; i += 1; continue }
                    var e = i
                    while e < b.count, !Self.space(b[e]), !"|;&()<>\"'$".utf8.contains(b[e]) { e += 1 }
                    if e == i { i += 1; continue }
                    let w = text(i, e)
                    if l.words.contains(w) { mark(i, e, .keyword); fresh = l.name == "Shell" ? w != "in" && w != "for" && w != "export" && w != "local" : false }
                    else if first, let eq = w.firstIndex(of: "=") { mark(i, i + w[..<eq].utf8.count, .type); fresh = false; i = plain + 1 }
                    else if first, l.name == "Shell" { mark(i, e, .call) } else { i = e }
                    continue
                }
                if l.family == .css {
                    if c == 123 { depth += 1; i += 1; continue }
                    if c == 125 { depth -= 1; i += 1; continue }
                    if c == 64 { mark(i, word(i + 1, dashes: true), .keyword); continue }
                    if c == 35 { let e = word(i + 1, dashes: true); mark(i, max(e, i + 1), depth > 0 ? .number : .call); continue }
                    if c == 46, Self.letter(at(i + 1)) { mark(i, word(i + 1, dashes: true), .call); continue }
                    if Self.letter(c) || c == 45 && (at(i + 1) == 45 || Self.letter(at(i + 1))) {
                        let e = word(i + 1, dashes: true)
                        if depth > 0, at(skipSpaces(e)) == 58 { mark(i, e, .type) } else if at(e) == 40 { mark(i, e, .call) } else if depth <= 0 { mark(i, e, .keyword) } else { i = e }
                        continue
                    }
                }
                if Self.digit(c) || c == 46 && Self.digit(at(i + 1)) {
                    var k = i + 1
                    while k < b.count, Self.letter(b[k]) || Self.digit(b[k]) || b[k] == 46 && Self.digit(at(k + 1)) || b[k] == 37 && l.family == .css { k += 1 }
                    mark(i, k, .number)
                    continue
                }
                if Self.letter(c) {
                    let e = word(i), w = text(i, e), member = at(i - 1) == 46
                    let called = at(e) == 40
                    if !member, l.words.contains(l.caseless ? w.lowercased() : w) { mark(i, e, .keyword) }
                    else if called { mark(i, e, c >= 65 && c <= 90 ? .type : .call) }
                    else if c >= 65, c <= 90, !l.caseless, l.family == .code { mark(i, e, .type) }
                    else { i = e }
                    continue
                }
                // @State, @decorator, #include, #available
                if c == 64 || c == 35, Self.letter(at(i + 1)) { mark(i, word(i + 1), .keyword); continue }
                i += 1
            }
        }
    }
}
