import Foundation

/// One folder the user has opened. Nothing here reaches outside it.
public struct Workspace: Sendable, Equatable {
    public struct Problem: LocalizedError, Equatable { public let errorDescription: String?; init(_ s: String) { errorDescription = s } }
    /// What a file held before and after, so it can be put back.
    public struct Change: Equatable, Sendable {
        public let file: URL
        public let before: Data?
        public var after: Data
    }

    public let root: URL

    public init(_ path: String) throws {
        guard let real = Self.real(NSString(string: path).expandingTildeInPath) else { throw Problem("There is no folder at \(path).") }
        var folder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: real, isDirectory: &folder), folder.boolValue else { throw Problem("\(path) is not a folder.") }
        if let why = Self.offLimits(real) { throw Problem(why) }
        root = URL(fileURLWithPath: real, isDirectory: true)
    }

    private static func real(_ path: String) -> String? {
        guard let p = realpath(path, nil) else { return nil }
        defer { free(p) }
        return String(cString: p)
    }

    /// Folders too wide or too private to hand to a model.
    static func offLimits(_ path: String) -> String? {
        let home = real(NSHomeDirectory()) ?? NSHomeDirectory(), low = path.lowercased(), h = home.lowercased()
        if ["/", "/users", h].contains(low) || low.hasPrefix("/system") || low.hasPrefix("/private/etc") || low.hasPrefix("/private/var/db") { return "That is too much to open at once. Choose a folder inside it." }
        for p in ["/library", "/.ssh", "/.aws", "/.gnupg", "/.config", "/.claude", "/.codex"] where low == h + p || low.hasPrefix(h + p + "/") {
            return "That folder holds private settings, so Tandem does not open it."
        }
        return nil
    }

    /// Follows links before checking, so none can lead out of the folder.
    public func locate(_ path: String) throws -> URL {
        let full = path.hasPrefix("/") || path.hasPrefix("~") ? NSString(string: path).expandingTildeInPath : root.path + "/" + path
        var there = URL(fileURLWithPath: full).standardizedFileURL.path, missing: [String] = []
        while Self.real(there) == nil, there != "/" {
            // A link to somewhere that does not exist would be followed when written to.
            if (try? FileManager.default.destinationOfSymbolicLink(atPath: there)) != nil { throw Problem("\(path) is a broken link.") }
            missing.insert(NSString(string: there).lastPathComponent, at: 0)
            there = NSString(string: there).deletingLastPathComponent
        }
        let whole = ([Self.real(there) ?? "/"] + missing).joined(separator: "/").replacingOccurrences(of: "//", with: "/")
        guard whole == root.path || whole.hasPrefix(root.path + "/") else { throw Problem("\(path) is outside the open folder.") }
        return URL(fileURLWithPath: whole)
    }

    public func name(_ url: URL) -> String { url.path == root.path ? "." : String(url.path.dropFirst(root.path.count + 1)) }

    /// Files that tend to hold keys and passwords. The user is asked before a model sees one.
    public static func isSecret(_ path: String) -> Bool {
        let parts = path.lowercased().split(separator: "/").map(String.init), n = parts.last ?? ""
        if [".env.example", ".env.sample", ".env.template"].contains(n) { return false }
        if parts.contains(where: { [".ssh", ".aws", ".gnupg"].contains($0) }) { return true }
        if n == ".env" || n.hasPrefix(".env.") || n.hasSuffix(".env") || [".netrc", ".npmrc", ".pypirc", ".git-credentials", ".dev.vars"].contains(n) { return true }
        if ["pem", "key", "p12", "pfx", "keystore", "jks", "p8", "mobileprovision"].contains(NSString(string: n).pathExtension) { return true }
        return n.hasPrefix("id_rsa") || n.hasPrefix("id_ed25519") || n.hasPrefix("id_ecdsa") || n.hasPrefix("credentials") || n.hasPrefix("secrets.") || n.hasPrefix("service-account")
    }

    static let skipped: Set<String> = [".git", "node_modules", ".build", "build", "dist", "DerivedData", ".next", "target", "vendor", ".venv", "venv", "__pycache__", "Pods", ".DS_Store", ".turbo", ".cache", "coverage"]

    public func list(_ path: String) throws -> String {
        let url = try locate(path)
        guard let all = try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey]) else { throw Problem("There is no folder called \(path) here.") }
        let names = all.filter { $0.lastPathComponent != ".DS_Store" }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }.map { u -> String in
            let folder = (try? u.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            return u.lastPathComponent + (folder ? "/" : "")
        }
        return names.isEmpty ? "(empty)" : names.prefix(300).joined(separator: "\n") + (names.count > 300 ? "\n… and \(names.count - 300) more" : "")
    }

    private func text(_ url: URL, _ path: String) throws -> String {
        guard let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int else { throw Problem("There is no file called \(path) here.") }
        guard size < 5_000_000 else { throw Problem("\(path) is too big to read.") }
        guard let data = try? Data(contentsOf: url) else { throw Problem("\(path) could not be read.") }
        guard !data.prefix(8_000).contains(0), let s = String(data: data, encoding: .utf8) else { throw Problem("\(path) is not a text file.") }
        return s
    }

    public func read(_ path: String, from: Int? = nil, to: Int? = nil) throws -> String {
        let all = try text(try locate(path), path)
        var lines = all.components(separatedBy: "\n")
        if lines.last == "" { lines.removeLast() }
        if lines.isEmpty { return "(empty file)" }
        let a = max(1, from ?? 1), b = min(lines.count, to ?? lines.count, a + 799)
        guard a <= b else { throw Problem("\(path) has \(lines.count) lines.") }
        var out = lines[(a - 1)..<b].joined(separator: "\n"), last = b
        if out.count > 30_000 {
            let cut = String(out.prefix(30_000))
            last = a - 1 + max(1, cut.components(separatedBy: "\n").count - 1)
            out = last >= a ? lines[(a - 1)..<max(a, last)].joined(separator: "\n") : cut
            if out.count > 40_000 { out = String(out.prefix(30_000)) + "…" }
        }
        return a == 1 && last == lines.count ? out : "(lines \(a) to \(last) of \(lines.count))\n" + out
    }

    /// The files worth looking in: what git knows about, or everything outside the usual build folders.
    func files(under url: URL) -> [URL] {
        if let out = Self.git(["ls-files", "-co", "--exclude-standard", "-z"], in: url) {
            return out.split(separator: "\0").prefix(20_000).map { url.appendingPathComponent(String($0)) }
        }
        var out: [URL] = []
        let walk = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey])
        while let u = walk?.nextObject() as? URL, out.count < 20_000 {
            if Self.skipped.contains(u.lastPathComponent) { walk?.skipDescendants(); continue }
            if (try? u.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true { out.append(u) }
        }
        return out
    }

    public func search(_ words: String, in path: String) throws -> String {
        let start = try locate(path)
        var folder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: start.path, isDirectory: &folder) else { throw Problem("There is nothing called \(path) here.") }
        var found: [String] = [], more = false
        for f in folder.boolValue ? files(under: start) : [start] {
            // A link inside the folder may still lead outside it.
            guard let real = try? locate(f.path), !Self.isSecret(real.path), let s = try? text(real, ""), s.count < 1_000_000, s.range(of: words, options: .caseInsensitive) != nil else { continue }
            for (i, line) in s.components(separatedBy: "\n").enumerated() where line.range(of: words, options: .caseInsensitive) != nil {
                if found.count == 80 { more = true; break }
                found.append("\(name(real)):\(i + 1): \(line.trimmingCharacters(in: .whitespaces).prefix(200))")
            }
            if more { break }
        }
        return found.isEmpty ? "Nothing found." : found.joined(separator: "\n") + (more ? "\n… and more. Search for something narrower." : "")
    }

    // MARK: Changing files

    /// Works out what a change would do, without doing it.
    public func plan(_ d: Deed) throws -> Change {
        switch d {
        case .edit(let path, let old, let new):
            let url = try writable(path), s = try text(url, path)
            let count = s.components(separatedBy: old).count - 1
            guard count == 1 else {
                throw Problem(count == 0 ? "Those lines are not in \(path). Read it again and copy them exactly." : "Those lines are in \(path) \(count) times. Include more around them.")
            }
            guard old != new else { throw Problem("That changes nothing.") }
            return Change(file: url, before: Data(s.utf8), after: Data(s.replacingOccurrences(of: old, with: new).utf8))
        case .write(let path, let whole):
            let url = try writable(path)
            var folder: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &folder) {
                if folder.boolValue { throw Problem("\(path) is a folder.") }
                guard let before = try? Data(contentsOf: url) else { throw Problem("\(path) could not be read.") }
                return Change(file: url, before: before, after: Data(whole.utf8))
            }
            return Change(file: url, before: nil, after: Data(whole.utf8))
        default: throw Problem("Nothing to change.")
        }
    }

    private func writable(_ path: String) throws -> URL {
        let url = try locate(path)
        // Git runs programs named in here.
        if name(url).lowercased().split(separator: "/").contains(".git") { throw Problem("Files inside .git are left alone.") }
        return url
    }

    public func apply(_ c: Change) throws {
        // It may have been changed while the question was on screen.
        guard (try? Data(contentsOf: c.file)) == c.before else { throw Problem("\(name(c.file)) has changed since it was read. Read it again.") }
        guard try locate(c.file.path).path == c.file.path else { throw Problem("\(name(c.file)) has moved.") }
        try FileManager.default.createDirectory(at: c.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Written in place, which keeps the file's permissions.
        try c.after.write(to: c.file)
    }

    /// Puts files back as they were. Any the user has changed since are left alone, and named.
    public static func undo(_ changes: [Change]) -> [String] {
        changes.compactMap { c in
            guard (try? Data(contentsOf: c.file)) == c.after else { return c.file.lastPathComponent }
            do { if let b = c.before { try b.write(to: c.file) } else { try FileManager.default.trashItem(at: c.file, resultingItemURL: nil) } } catch { return c.file.lastPathComponent }
            return nil
        }
    }

    // MARK: Git

    /// Only ever used to look. Nothing a repository sets up for itself is run.
    static func git(_ arguments: [String], in folder: URL) -> String? {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = ["-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null", "-c", "core.quotePath=false", "--no-optional-locks"] + arguments
        p.currentDirectoryURL = folder
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
    }

    public struct Changed: Identifiable, Equatable, Sendable {
        public var id: String { path }
        public let path: String, lines: [String], added: Int, removed: Int, isNew: Bool
    }

    /// Everything not committed yet. Nil when the folder is not in git.
    public func changes() -> [Changed]? {
        guard let status = Self.git(["status", "--porcelain", "-z", "-uall", "--no-renames", "."], in: root), let top = Self.git(["rev-parse", "--show-toplevel"], in: root) else { return nil }
        let base = URL(fileURLWithPath: top.trimmingCharacters(in: .newlines))
        return status.split(separator: "\0").prefix(200).map { entry in
            let path = String(entry.dropFirst(3)), url = base.appendingPathComponent(path)
            if Self.isSecret(path) { return Changed(path: path, lines: ["@"], added: 0, removed: 0, isNew: entry.hasPrefix("?")) }
            let before = Self.git(["show", "--no-textconv", "HEAD:" + path], in: base)
            let now = (try? text(url, path)) ?? ""
            let d = Diff.lines(before ?? "", now)
            return Changed(path: path, lines: d.lines, added: d.added, removed: d.removed, isNew: before == nil)
        }
    }

    /// What a model is told about the folder before it starts.
    public func introduction() -> String {
        var out = "The open folder is \(NSString(string: root.path).abbreviatingWithTildeInPath)."
        if let b = Self.git(["branch", "--show-current"], in: root)?.trimmingCharacters(in: .whitespacesAndNewlines), !b.isEmpty { out += " It is a git repository, on the branch \(b)." }
        if let top = try? list(".") { out += "\nIn it:\n" + top.split(separator: "\n").prefix(80).joined(separator: "\n") }
        for n in ["AGENTS.md", "CLAUDE.md"] {
            if let t = try? read(n) { out += "\n\nFrom its \(n), notes on how to work here:\n" + String(t.prefix(6_000)); break }
        }
        return out
    }

    // MARK: Finding folders

    /// Folders with this name in the usual places. Exact names win over ones that only contain it.
    public static func find(_ name: String, in places: [String]? = nil) -> [String] {
        let typed = NSString(string: name.trimmingCharacters(in: .whitespaces)).expandingTildeInPath
        if typed.hasPrefix("/") { return FileManager.default.fileExists(atPath: typed) ? [typed] : [] }
        func plain(_ s: String) -> String { String(s.lowercased().filter { $0.isLetter || $0.isNumber }) }
        let want = plain(name)
        guard want.count > 1 else { return [] }
        let usual = ["Developer", "Desktop", "Documents", "Projects", "projects", "Code", "code", "dev", "src", "repos", "Downloads"].map { NSHomeDirectory() + "/" + $0 }
        var exact: [String] = [], close: [String] = [], seen = Set<String>()
        for place in places ?? usual {
            var level = [place]
            for depth in 0..<3 {
                var next: [String] = []
                for folder in level {
                    for n in ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).sorted() where !n.hasPrefix(".") && !skipped.contains(n) {
                        let path = folder + "/" + n
                        guard (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])).map({ $0.isDirectory == true && $0.isPackage != true }) == true else { continue }
                        guard let id = real(path)?.lowercased(), seen.insert(id).inserted else { continue }
                        let p = plain(n)
                        if p == want { exact.append(path) } else if depth < 2, p.contains(want) || (want.count > 4 && p.count > 4 && want.contains(p)) { close.append(path) }
                        // A project's own insides are not other projects.
                        if !FileManager.default.fileExists(atPath: path + "/.git") { next.append(path) }
                    }
                }
                level = Array(next.prefix(400))
            }
        }
        return Array((exact.isEmpty ? close : exact).prefix(8))
    }
}

/// Which commands may run without asking: only ones that cannot change anything or look outside the folder.
public enum Commands {
    public static func isHarmless(_ command: String) -> Bool {
        let words = command.split(separator: " ").map(String.init)
        guard let first = words.first, !command.contains("\n") else { return false }
        let rest = Array(words.dropFirst())
        func plain(_ w: String) -> Bool {
            w.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "_./-=".contains($0)) } && !w.hasPrefix("/") && !w.contains("..")
        }
        guard rest.allSatisfy(plain) else { return false }
        switch first {
        case "pwd": return rest.isEmpty
        case "ls": return true
        case "git":
            guard let what = rest.first else { return false }
            let flags = rest.dropFirst()
            let known: Set = ["--stat", "--oneline", "--short", "-s", "--name-only", "--staged", "--cached", "-b", "-5", "-10", "-20"]
            return what == "branch" ? flags.isEmpty : ["status", "log", "diff"].contains(what) && flags.allSatisfy { !$0.hasPrefix("-") || known.contains($0) }
        default: return false
        }
    }
}
