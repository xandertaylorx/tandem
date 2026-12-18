import Foundation

/// A child process that speaks newline-delimited JSON on stdin and stdout.
final class LineProcess: @unchecked Sendable {
    private let process = Process()
    private let input = Pipe()
    private let writeQueue = DispatchQueue(label: "tandem.process.write")
    let lines: AsyncStream<[String: Any]>

    init(path: String, arguments: [String], environment: [String: String]) throws {
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = try Self.emptyDirectory()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice

        let (stream, continuation) = AsyncStream<[String: Any]>.makeStream()
        lines = stream
        var buffer = Data()
        output.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                continuation.finish()
                return
            }
            buffer.append(data)
            while let nl = buffer.firstIndex(of: 10) {
                let line = buffer[buffer.startIndex..<nl]
                if let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] { continuation.yield(object) }
                buffer.removeSubrange(buffer.startIndex...nl)
            }
        }
        signal(SIGPIPE, SIG_IGN)
        try process.run()
    }

    var isRunning: Bool { process.isRunning }

    func send(_ object: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: object) else { return }
        let handle = input.fileHandleForWriting
        writeQueue.async { try? handle.write(contentsOf: data + [10]) }
    }

    func stop() {
        try? input.fileHandleForWriting.close()
        if process.isRunning { process.terminate() }
    }

    deinit { stop() }

    /// The CLIs run in an empty folder so they never pick up a project's files or settings.
    private static func emptyDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tandem-session", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

/// Finds command-line tools. Apps opened from Finder do not inherit the shell's PATH.
public enum ToolLocator {
    public static func claude() -> String? {
        find("claude", extra: ["~/.local/bin/claude", "~/.claude/local/claude"])
    }

    public static func codex() -> String? {
        find("codex", extra: ["/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex",
                              "/Applications/Codex.app/Contents/Resources/codex"])
    }

    private static func find(_ name: String, extra: [String]) -> String? {
        let path = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map { "\($0)/\(name)" }
        let common = ["/opt/homebrew/bin/", "/usr/local/bin/", "~/.bun/bin/", "~/.npm-global/bin/", "~/.volta/bin/"].map { $0 + name }
        return (path + extra + common).map { NSString(string: $0).expandingTildeInPath }
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static func environment(removing prefixes: [String]) -> [String: String] {
        var env = ProcessInfo.processInfo.environment.filter { key, _ in !prefixes.contains { key.hasPrefix($0) } }
        // npm-installed CLIs are scripts that need to find node.
        env["PATH"] = ["/opt/homebrew/bin", "/usr/local/bin", env["PATH"] ?? "/usr/bin:/bin"].joined(separator: ":")
        return env
    }
}
