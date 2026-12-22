import Foundation

/// Starts programs in a group of their own, so that everything they start can be stopped with them.
public enum Spawn {
    /// Runs `path` reading and writing the given files. With `terminal`, that terminal belongs to it.
    static func start(_ path: String, _ arguments: [String], _ env: [String: String], in folder: String, output: Int32 = -1, terminal: String? = nil) throws -> pid_t {
        var files: posix_spawn_file_actions_t?, how: posix_spawnattr_t?
        posix_spawn_file_actions_init(&files); posix_spawnattr_init(&how)
        defer { posix_spawn_file_actions_destroy(&files); posix_spawnattr_destroy(&how) }
        posix_spawn_file_actions_addchdir_np(&files, folder)
        var flags = Int16(POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK)
        if let terminal {
            flags |= Int16(POSIX_SPAWN_SETSID)
            posix_spawn_file_actions_addopen(&files, 0, terminal, O_RDWR, 0)
            posix_spawn_file_actions_adddup2(&files, 0, 1)
            posix_spawn_file_actions_adddup2(&files, 0, 2)
        } else {
            flags |= Int16(POSIX_SPAWN_SETPGROUP)
            posix_spawnattr_setpgroup(&how, 0)
            posix_spawn_file_actions_addopen(&files, 0, "/dev/null", O_RDONLY, 0)
            posix_spawn_file_actions_adddup2(&files, output, 1)
            posix_spawn_file_actions_adddup2(&files, output, 2)
        }
        // Tandem ignores broken pipes. Programs it starts should not.
        var all = sigset_t(), none = sigset_t()
        sigfillset(&all); sigemptyset(&none)
        posix_spawnattr_setsigdefault(&how, &all); posix_spawnattr_setsigmask(&how, &none)
        posix_spawnattr_setflags(&how, flags)
        var argv: [UnsafeMutablePointer<CChar>?] = arguments.map { strdup($0) } + [nil]
        var envp: [UnsafeMutablePointer<CChar>?] = env.map { strdup($0.key + "=" + $0.value) } + [nil]
        defer { argv.forEach { free($0) }; envp.forEach { free($0) } }
        var pid: pid_t = 0
        let error = posix_spawn(&pid, path, &files, &how, &argv, &envp)
        guard error == 0 else { throw ProviderError("Could not start \(path): \(String(cString: strerror(error)))") }
        return pid
    }

    /// The PATH of the user's own shell. Apps opened from Finder do not get it.
    private static let path = Task<String?, Never>.detached {
        let mark = "tandem-path:"
        guard let r = try? await run("echo; echo \(mark)$PATH", in: NSHomeDirectory(), interactive: true, limit: 5) else { return nil }
        return r.output.components(separatedBy: "\n").last { $0.hasPrefix(mark) }.map { String($0.dropFirst(mark.count)) }
    }

    static func environment() -> [String: String] {
        // Whatever Tandem was started with to reach a model stays with Tandem.
        ToolLocator.environment(removing: ["CLAUDE", "ANTHROPIC_", "OPENAI_", "CODEX_", "TANDEM_"])
    }

    public struct Result: Sendable { public let output: String; public let status: Int32; public let timedOut: Bool }

    /// Runs one command to its end. Stopped, with everything it started, when the task is cancelled or time is up.
    public static func shell(_ command: String, in folder: String, limit: Double = 180, output: @escaping @Sendable (String) -> Void = { _ in }) async throws -> Result {
        try await run(command, in: folder, path: await path.value, limit: limit, output: output)
    }

    private static func run(_ command: String, in folder: String, interactive: Bool = false, path: String? = nil, limit: Double, output: @escaping @Sendable (String) -> Void = { _ in }) async throws -> Result {
        var ends: [Int32] = [0, 0]
        guard pipe(&ends) == 0 else { throw ProviderError("Could not run the command.") }
        var env = environment()
        if let path { env["PATH"] = path }
        if !interactive { env.merge(["TERM": "dumb", "NO_COLOR": "1", "PAGER": "cat", "GIT_PAGER": "cat", "GIT_TERMINAL_PROMPT": "0"]) { $1 } }
        let shell = env["SHELL"].flatMap { $0.hasSuffix("zsh") || $0.hasSuffix("bash") ? $0 : nil } ?? "/bin/zsh"
        let pid: pid_t
        do { pid = try start(shell, [shell, interactive ? "-ilc" : "-lc", command], env, in: folder, output: ends[1]) } catch { close(ends[0]); close(ends[1]); throw error }
        close(ends[1])
        let from = ends[0], heard = Heard()
        let reading = DispatchSource.makeReadSource(fileDescriptor: from, queue: DispatchQueue(label: "tandem.shell"))
        _ = fcntl(from, F_SETFL, O_NONBLOCK)
        let ended = AsyncStream<Void>.makeStream()
        reading.setEventHandler {
            var buffer = [UInt8](repeating: 0, count: 32_768)
            let n = read(from, &buffer, buffer.count)
            if n > 0 { heard.add(buffer[..<n]); output(heard.text) } else if n == 0 || errno != EAGAIN { reading.cancel() }
        }
        reading.setCancelHandler { close(from); ended.continuation.finish() }
        reading.resume()
        let clock = Task.detached { () -> Bool in
            try? await Task.sleep(for: .seconds(limit))
            if Task.isCancelled { return false }
            killpg(pid, SIGTERM); try? await Task.sleep(for: .seconds(1)); killpg(pid, SIGKILL)
            return true
        }
        let status = await withTaskCancellationHandler {
            await Task.detached { () -> Int32 in var s: Int32 = 0; while waitpid(pid, &s, 0) == -1, errno == EINTR {}; return s }.value
        } onCancel: { killpg(pid, SIGKILL) }
        clock.cancel()
        // Anything it left running would hold the output open for ever.
        let late = Task.detached { try? await Task.sleep(for: .milliseconds(250)); killpg(pid, SIGKILL); reading.cancel() }
        for await _ in ended.stream {}
        late.cancel()
        killpg(pid, SIGKILL)
        let over = await clock.value
        return Result(output: heard.text, status: status & 0x7f == 0 ? status >> 8 & 0xff : 128 + status & 0x7f, timedOut: over)
    }

    /// Keeps the beginning and the end of what was written. The middle of a long log matters least.
    private final class Heard: @unchecked Sendable {
        private let lock = NSLock()
        private var head = Data(), tail = Data(), lost = 0
        func add(_ bytes: ArraySlice<UInt8>) {
            lock.lock(); defer { lock.unlock() }
            let room = 6_000 - head.count
            if room > 0 { head.append(contentsOf: bytes.prefix(room)) }
            tail.append(contentsOf: bytes.dropFirst(max(0, room)))
            if tail.count > 20_000 { lost += tail.count - 14_000; tail = Data(tail.suffix(14_000)) }
        }
        var text: String {
            lock.lock(); defer { lock.unlock() }
            let whole = lost == 0 ? String(decoding: head + tail, as: UTF8.self) : String(decoding: head, as: UTF8.self) + "\n… \(lost) characters left out …\n" + String(decoding: tail, as: UTF8.self)
            return whole.replacingOccurrences(of: "\u{1B}\\[[0-9;?]*[A-Za-z]", with: "", options: .regularExpression)
        }
    }
}
