import AppKit
import Carbon.HIToolbox
import TandemCore

/// Runs one request from start to finish: look, ask the model, act on each line as it arrives, repeat.
@MainActor
final class Agent: ObservableObject {
    enum Phase: Equatable { case idle, thinking, acting, paused, approval, watching }
    struct Entry: Identifiable { let id = UUID(); let text: String; var failed = false }
    struct Timing { var screen = 0; var firstWord = 0; var firstAction = 0; var total = 0 }

    @Published var phase: Phase = .idle
    @Published var message = ""
    @Published var isError = false
    @Published var log: [Entry] = []
    @Published var approval: String?
    @Published var timing: Timing?

    let settings: Settings
    let observer = Observer()
    let actuator: Actuator
    let overlay: Overlay
    let input = UserInput()
    /// Gives the keyboard back to the user's app. Returns false while they are typing to Tandem.
    var releaseKeyboard: () -> Bool = { true }
    var speak: (String) -> Void = { _ in }
    /// Development only: sees everything exchanged with the model.
    var trace: ((String) -> Void)?

    private var provider: (any ModelProvider)?
    private var providerConfig: ProviderConfig?
    private var seesImages = true
    private var lastMap: ScreenMap?
    private var task: Task<Void, Never>?
    private var runID = 0
    private var steer: [String] = []
    private var declined = false
    private var decision: CheckedContinuation<Bool, Never>?
    private var started = CFAbsoluteTimeGetCurrent()

    init(settings: Settings) {
        self.settings = settings
        actuator = Actuator(ax: observer.ax)
        overlay = Overlay(ax: observer.ax)
        actuator.showPointer = { [weak self] in self?.overlay.movePointer($0, $1) }
        input.onStop = { [weak self] in self?.stop() }
        input.onPointer = { [weak self] in self?.overlay.pointerMoved() }
        applySettings()
    }

    var running: Bool { phase != .idle }

    func applySettings() {
        actuator.speed = settings.speed
        let blocked = Safety.alwaysBlocked.union(settings.blocked)
        if observer.blocked != blocked { observer.blocked = blocked }
    }

    // MARK: Conversation

    /// Opens the screen feed and the model connection before they are needed.
    func warm() {
        input.start()
        Task { await observer.warm() }
        Task { try? await prepare() }
    }

    private func prepare() async throws {
        let config = settings.config()
        if provider == nil || providerConfig != config {
            let old = provider
            provider = config.make()
            providerConfig = config
            lastMap = nil
            if let old { Task { await old.shutdown() } }
            do { try await provider!.begin(system: settings.systemPrompt) } catch { provider = nil; throw error }
            seesImages = await ModelCatalog.seesImages(config)
        }
    }

    func newConversation() {
        stop()
        let old = provider
        provider = nil
        lastMap = nil
        observer.ax.reset()
        overlay.clear()
        log = []
        message = ""
        isError = false
        timing = nil
        Task { await old?.shutdown(); try? await prepare() }
    }

    /// Handles anything the user types or says: a new request, a correction, an answer or an approval.
    func submit(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if Instant.parse(text) == .stop { stop(); return }
        if decision != nil {
            let t = text.lowercased().trimmingCharacters(in: .punctuationCharacters)
            if ["yes", "yeah", "yep", "ok", "okay", "approve", "go ahead", "do it", "confirm"].contains(t) { decide(true); return }
            decide(false)
            if ["no", "nope", "don't", "deny"].contains(t) { return }
        }
        if running { steer.append(text); Task { await provider?.cancel() }; return }
        runID += 1
        let id = runID
        started = CFAbsoluteTimeGetCurrent()
        log = []
        message = ""
        isError = false
        timing = Timing()
        steer = []
        phase = .thinking
        input.active = true
        task = Task {
            do { try await run(text) } catch is CancellationError {} catch {
                if id == runID { isError = true; message = error.localizedDescription }
            }
            if id == runID { finish() }
        }
    }

    private func finish() {
        phase = .idle
        input.active = false
        overlay.model.working = nil
        if timing != nil { timing!.total = elapsed() }
        task = nil
    }

    func stop() {
        guard running else { return }
        runID += 1
        task?.cancel()
        decide(false)
        Task { await provider?.cancel() }
        message = "Stopped."
        isError = false
        finish()
    }

    func decide(_ yes: Bool) {
        approval = nil
        decision?.resume(returning: yes)
        decision = nil
    }

    private func elapsed() -> Int { Int((CFAbsoluteTimeGetCurrent() - started) * 1000) }

    // MARK: The loop

    private enum Next { case proceed, look, finished }

    private func run(_ request: String) async throws {
        if !AXReader.allowed || !ScreenStream.allowed {
            throw ProviderError("Tandem needs Accessibility and Screen Recording. Open Settings › Permissions.")
        }
        if let instant = Instant.parse(request), await perform(instant) { return }
        try await prepare()
        var note = "USER: \(request)", goal = request
        var wantPicture = settings.pictures == .always, readText = false
        var recent: [String] = [], actions: [String] = [], silent = 0

        for step in 0..<120 {
            try Task.checkCancellation()
            phase = .thinking
            let t = CFAbsoluteTimeGetCurrent()
            var now = await observer.observe(forceText: readText)
            if settings.provider.isLocal { now.map = now.map.trimmed(to: 110, for: goal) }
            if step == 0 { timing?.screen = Int((CFAbsoluteTimeGetCurrent() - t) * 1000) }
            if now.isPrivate {
                throw ProviderError("\(now.map.app) is on the private list, so Tandem will not look at it or use it.")
            }
            overlay.model.working = settings.guide ? nil : now.map.display
            guard let provider else { return }

            let picture = settings.pictures != .never && seesImages && (wantPicture || now.usedRecognition)
            let jpeg = picture ? observer.stream.jpeg(size: now.map.size) : nil
            if wantPicture, jpeg == nil, settings.pictures != .always { note += "\nNo picture is available; the text on the screen was read instead." }
            let map = await provider.takeForgotten() ? now.map.describe() : now.map.describe(since: lastMap)
            lastMap = now.map
            // Repeating an action is only a problem when the screen did not change in between.
            let screen = now.map.describe().hashValue
            wantPicture = settings.pictures == .always
            readText = false

            var parser = CommandStream(), notes: [String] = [], next = Next.proceed, acted = 0, moved = false
            trace?("\n>>> \(note)\n\(map)\n<<< ")
            let stream = try await provider.stream(Turn(text: note + "\n" + map, image: jpeg))

            func take(_ commands: [Command]) async throws {
                for c in commands where next == .proceed {
                    try Task.checkCancellation()
                    if !steer.isEmpty { next = .look; return }
                    if timing?.firstAction == 0 { timing?.firstAction = elapsed() }
                    if c == .look { wantPicture = true; readText = true }
                    acted += 1
                    if c.controlsMac { moved = true }
                    next = await execute(c, now, &notes)
                    if c.controlsMac { recent.append("\(c)|\(screen)"); actions.append("\(c)") }
                }
            }
            for try await delta in stream {
                if timing?.firstWord == 0 { timing?.firstWord = elapsed() }
                trace?(delta)
                try await take(parser.feed(delta))
                if next != .proceed { break }
            }
            if next == .proceed { try await take(parser.finish()) } else { await provider.cancel() }
            try Task.checkCancellation()

            if !steer.isEmpty {
                goal += "; " + steer.joined(separator: "; ")
                note = (notes + steer.map { "USER: \($0)" }).joined(separator: "\n")
                steer = []
                continue
            }
            if next == .finished { return }
            if acted == 0 {
                silent += 1
                if silent > 1 { throw ProviderError("The model did not give any instructions. Try another model.") }
                notes.append("No command was given. Reply with commands, or done.")
            } else {
                silent = 0
                // Only talked or drew, and did not ask to see more: the request has been answered.
                if next == .proceed, !moved, notes.isEmpty { return }
            }
            if recent.suffix(3).count == 3, Set(recent.suffix(3)).count == 1 {
                notes.append("You have repeated the same action three times. Try something else or ask.")
                if recent.suffix(6).count == 6, Set(recent.suffix(6)).count == 1 { throw ProviderError("Stopped: the same step kept repeating.") }
            }
            if actions.last?.hasPrefix("click") == true, actions.suffix(5).count == 5, Set(actions.suffix(5)).count == 1 {
                throw ProviderError("Stopped: the same control was clicked five times in a row.")
            }
            await observer.stream.settle()
            // Small models lose track of multi-step work without a reminder of what is already done.
            let steps = log.filter { !$0.failed }.suffix(12).map(\.text).joined(separator: "; ")
            note = (notes + ["TASK: \(goal)", steps.isEmpty ? "" : "ALREADY DONE, do not repeat: \(steps)",
                             "Continue with the next step, or say done."]).filter { !$0.isEmpty }.joined(separator: "\n")
        }
        throw ProviderError("Stopped after 120 steps without finishing.")
    }

    private func perform(_ action: Instant.Action) async -> Bool {
        var notes: [String] = []
        declined = false
        func all(_ commands: [Command], _ now: Observation) async {
            for c in commands { if await execute(c, now, &notes) != .proceed { break } }
            // These notes are worded for a model; say it plainly here.
            if declined { message = "Not done." } else if let n = notes.last { message = n; isError = true }
        }
        let empty = Observation(map: ScreenMap(app: "", window: "", display: .zero, size: .init(width: 1, height: 1), elements: []), pid: 0)
        switch action {
        case .stop: return true
        case .openApp(let name):
            guard Apps.find(name) != nil else { return false }
            await all([.open(name)], empty)
        case .showNumbers:
            let now = await observer.observe()
            if now.isPrivate { return false }
            lastMap = nil
            overlay.numbers(now.map)
        case .clickLabel(let label):
            let now = await observer.observe()
            // "Click 7" means the number drawn on screen if numbers are showing, otherwise a button named 7.
            if let n = Int(label), overlay.model.numbers.contains(where: { $0.id == n }), !now.isPrivate {
                await all([.click(.element(n), .single)], now)
                overlay.clearNumbers()
                lastMap = nil
                return true
            }
            let hits = now.map.elements.filter { $0.label.lowercased() == label && $0.role != "text" && $0.role != "image" }
            // Anything ambiguous goes to the model.
            guard !now.isPrivate, hits.count == 1 else { return false }
            lastMap = nil
            await all([.click(.element(hits[0].id), .single)], now)
        case .run(let commands):
            let now = await observer.glance()
            if now.isPrivate { return false }
            lastMap = nil
            await all(commands, now)
            overlay.clearNumbers()
        }
        timing?.firstAction = timing?.firstAction == 0 ? elapsed() : timing!.firstAction
        return true
    }

    // MARK: Executing

    private func execute(_ c: Command, _ now: Observation, _ notes: inout [String]) async -> Next {
        switch c {
        case .say(let s): message = s; speak(s); return .proceed
        case .done(let s): if !s.isEmpty { message = s; speak(s) }; return .finished
        case .ask(let s): message = s; speak(s); return .finished
        case .remember(let s):
            if !settings.memory.contains(s) { settings.memory.append(s) }
            log.append(Entry(text: c.summary))
            return .proceed
        case .look: return .look
        case .wait(let s): try? await Task.sleep(for: .seconds(s)); return .look
        case .display(let n):
            if !observer.choose(display: n) { notes.append("There is no display \(n).") }
            return .look
        case .watch(let s):
            phase = .watching
            await observer.stream.settle()
            let changed = await observer.stream.waitForChange(limit: s)
            while input.busy, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(100)) }
            notes.append(changed ? "The screen changed." : "Nothing changed while watching.")
            return .look
        case .clear: overlay.clear(); return .proceed
        case .color(let a, let b):
            if !overlay.color(a, b) { notes.append("Unknown colour \(a).") }
            return .proceed
        case .line(let points): overlay.line(points.map(now.map.toScreen)); return .proceed
        case .mark(let kind, let target, let text):
            guard var r = await actuator.locate(target, in: now.map) else {
                notes.append("Could not draw: that element is gone.")
                return .look
            }
            if case .point = target, kind != .note, kind != .write { r = r.insetBy(dx: -22, dy: -22) }
            var anchor: Int?
            if case .element(let id) = target { anchor = id }
            overlay.add(kind, at: r, anchor: anchor, text: text)
            return .proceed
        default: break
        }

        if settings.guide, c.controlsMac {
            notes.append("Teaching mode is on: draw the step and use watch instead of doing it.")
            return .look
        }
        // The person always wins. If they used the Mac, look again before doing anything.
        if await waitForUser() {
            notes.append("The user used the Mac just now, so the screen may be different. “\(c.summary)” was not done.")
            return .look
        }
        let front = observer.target
        if let id = front?.bundleIdentifier, observer.blocked.contains(id) {
            notes.append("\(front?.localizedName ?? "This app") is private and cannot be used.")
            return .look
        }
        let pid = front?.processIdentifier ?? now.pid
        if pid != now.pid, pointsAtElement(c) { return .look }

        let focus = await observer.ax.focus(pid: pid)
        let context = Safety.Context(bundleID: front?.bundleIdentifier ?? "", window: now.map.window,
                                     targetLabel: await label(of: c, now.map), focusedLabel: focus.label)
        if let reason = Safety.reason(for: c, in: context) ?? (settings.confirmAll ? "continue" : nil) {
            guard await approve(c, reason, context) else {
                if Task.isCancelled { return .finished }
                declined = true
                notes.append("The user did NOT approve “\(c.summary)”. Do not try it again; ask what they want instead.")
                return .look
            }
            if case .confirm = c { notes.append("The user approved: \(c.summary)"); return .proceed }
            while input.busy, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(80)) }
        }
        if Task.isCancelled { return .finished }

        phase = .acting
        let entry = Entry(text: describe(c, context))
        log.append(entry)
        let outcome = await act(c, now, pid, focus)
        if case .failed(let why) = outcome {
            if let i = log.firstIndex(where: { $0.id == entry.id }) { log[i].failed = true }
            notes.append("FAILED “\(c.summary)”: \(why)")
            return .look
        }
        if settings.speed.pause > 0 { try? await Task.sleep(for: .seconds(settings.speed.pause)) }
        return .proceed
    }

    private func act(_ c: Command, _ now: Observation, _ pid: pid_t, _ focus: AXReader.Focus) async -> Outcome {
        switch c {
        case .click(let t, let kind):
            let r = await actuator.click(t, kind, in: now.map)
            if r == .ok { await observer.stream.settle(quiet: 0.04, limit: 0.25) }
            return r
        case .hover(let t): return await actuator.hover(t, in: now.map)
        case .drag(let a, let b): return await actuator.drag(a, b, in: now.map)
        case .scroll(let d, let n, let t):
            var p = CGPoint(x: now.map.display.midX, y: now.map.display.midY)
            if let t, let f = await actuator.locate(t, in: now.map) { p = CGPoint(x: f.midX, y: f.midY) }
            else if let w = now.windowFrame?.intersection(CGDisplayBounds(Displays.holding(now.windowFrame))), !w.isNull {
                p = CGPoint(x: w.midX, y: w.midY)
            }
            return await actuator.scroll(d, n, at: p)
        case .open(let name):
            let r = await actuator.open(app: name)
            await observer.stream.settle(quiet: 0.1, limit: 1.5)
            return r
        case .url(let text):
            guard let url = Safety.safeURL(text) else { return .failed("only web links can be opened") }
            NSWorkspace.shared.open(url)
            await observer.stream.settle(quiet: 0.25, limit: 3)
            return .ok
        case .menu(let path): return await actuator.menu(path, pid: pid)
        case .key(let k):
            guard await keyboardReady() else { return .failed("the keyboard was busy") }
            return await actuator.key(k)
        case .type(let s):
            if focus.secure || IsSecureEventInputEnabled() { return .failed("that is a password field; ask the user to fill it in") }
            guard await keyboardReady() else { return .failed("the keyboard was busy") }
            return await actuator.type(s) { [weak self] in self?.mayType(pid) ?? false }
        case .fill(let t, let s):
            if case .element(let id) = t, now.map.element(id)?.role == "password" {
                return .failed("that is a password field; ask the user to fill it in")
            }
            guard await keyboardReady() else { return .failed("the keyboard was busy") }
            let r = await actuator.click(t, .single, in: now.map)
            guard r == .ok else { return r }
            // Select-all must land in the field, so make sure it has the focus first.
            var ready = AXReader.Focus()
            for _ in 0..<15 {
                ready = await observer.ax.focus(pid: pid)
                if ready.editable || ready.secure { break }
                try? await Task.sleep(for: .milliseconds(20))
            }
            if ready.secure || IsSecureEventInputEnabled() { return .failed("that is a password field; ask the user to fill it in") }
            guard ready.editable else { return .failed("that field did not take the focus; click it, then use type") }
            _ = await actuator.key("cmd+a")
            if s.isEmpty { return await actuator.key("delete") }
            return await actuator.type(s) { [weak self] in self?.mayType(pid) ?? false }
        default: return .ok
        }
    }

    private func mayType(_ pid: pid_t) -> Bool {
        !Task.isCancelled && !input.busy && !IsSecureEventInputEnabled()
            && NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
    }

    private func keyboardReady() async -> Bool {
        for _ in 0..<600 {
            if releaseKeyboard() { return true }
            if Task.isCancelled { return false }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return false
    }

    private func waitForUser() async -> Bool {
        guard input.busy else { return false }
        phase = .paused
        while input.busy, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(80)) }
        return true
    }

    private func approve(_ c: Command, _ reason: String, _ context: Safety.Context) async -> Bool {
        phase = .approval
        if case .confirm(let s) = c { approval = s }
        else if reason == "continue" { approval = describe(c, context) + "?" }
        else { approval = "\(describe(c, context))? This may \(reason)." }
        speak(approval!)
        return await withCheckedContinuation { decision = $0 }
    }

    private func pointsAtElement(_ c: Command) -> Bool {
        func e(_ t: Target?) -> Bool { if case .element = t { return true }; return false }
        switch c {
        case .click(let t, _), .hover(let t), .fill(let t, _): return e(t)
        case .drag(let a, let b): return e(a) || e(b)
        case .scroll(_, _, let t): return e(t)
        default: return false
        }
    }

    /// What the target says it is right now, plus what it said when the model looked.
    private func label(of c: Command, _ map: ScreenMap) async -> String {
        let target: Target
        switch c {
        case .click(let t, _), .hover(let t), .fill(let t, _): target = t
        case .drag(_, let b): target = b
        default: return ""
        }
        switch target {
        case .element(let id):
            let known = map.element(id)?.label ?? ""
            guard let ref = observer.ax.element(id) else { return known }
            let live = await observer.ax.perform { ref.text(kAXTitleAttribute) ?? "" }
            return live.isEmpty || live == known ? known : "\(known) \(live)"
        case .point(let p): return map.element(at: map.toScreen(p))?.label ?? ""
        case .rect(let r): return map.element(at: map.toScreen(CGPoint(x: r.midX, y: r.midY)))?.label ?? ""
        }
    }

    private func describe(_ c: Command, _ context: Safety.Context) -> String {
        guard !context.targetLabel.isEmpty else { return c.summary }
        let name = "“\(context.targetLabel.prefix(50))”"
        switch c {
        case .click(_, .single): return "Click \(name)"
        case .click(_, .double): return "Double-click \(name)"
        case .click(_, .right): return "Right-click \(name)"
        case .fill(_, let s): return "Fill \(name) with “\(s.prefix(40))”"
        case .drag: return "Drag to \(name)"
        default: return c.summary
        }
    }
}
