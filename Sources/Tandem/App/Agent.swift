import AppKit
import Carbon.HIToolbox
import TandemCore

/// Runs one request from start to finish: look, ask the model, act on each line as it arrives, repeat.
@MainActor
final class Agent: ObservableObject {
    enum Phase: Equatable { case idle, thinking, acting, paused, suspended, approval, watching }
    struct Entry: Identifiable { let id = UUID(); let text: String; var failed = false }
    struct Timing { var screen = 0; var firstWord = 0; var firstAction = 0; var total = 0 }

    @Published var phase: Phase = .idle
    @Published var message = "" {
        didSet {
            if !message.isEmpty { record(isError ? "Problem" : "Tandem said", message) }
            if message.isEmpty { overlay.hush() } else if !inPanel { overlay.say(message, stays: asking) }
        }
    }
    /// Problems and long answers are read in the panel. Everything else appears on the screen, next to what it is about.
    var inPanel: Bool { !message.isEmpty && (isError || message.count > 320) }
    private var asking = false
    /// What just happened, shown for a moment where the request is typed.
    @Published private(set) var aside = ""
    private var asideEnds: Task<Void, Never>?
    @Published var isError = false
    @Published var log: [Entry] = []
    @Published var approval: String?
    @Published var timing: Timing?

    @Published private(set) var turns = 0
    @Published private(set) var picturesSent = 0
    @Published private(set) var watchStatus = ""
    var onStop: () -> Void = {}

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
    /// Where conversations are written down, unless that is switched off.
    var journal: Journal?

    private var provider: (any ModelProvider)?
    private var providerConfig: ProviderConfig?
    private var seesImages = true
    private var lastMap: ScreenMap?
    private var task: Task<Void, Never>?
    private var runID = 0
    private var goal = ""
    @Published private var usingModel = false
    private var drain: Task<Void, Never>?
    private var preparation: Task<Bool, Error>?
    private var preparedPrompt = ""
    private var preparedPictures: PictureMode?
    private var observedRevision = 0
    private var teaching = false
    private var gridPath: [CGRect] = []
    private var gridPID: pid_t?
    private var declined = false
    /// Things said while it works that add to the task instead of changing it.
    private var additions: [String] = []
    /// A link was opened and its page may still be loading. Waited for only when something needs it.
    private var pageLoading = false
    private var decision: CheckedContinuation<Bool, Never>?
    private var mildDecision = false
    /// The app the user has said Tandem may draw in, for the rest of this request.
    private var drawingIn: String?
    private var askedModel = false
    var onHide: () -> Void = {}
    var onChat: () -> Void = {}
    private var started = CFAbsoluteTimeGetCurrent()

    init(settings: Settings) {
        self.settings = settings
        actuator = Actuator(ax: observer.ax)
        overlay = Overlay(ax: observer.ax, stream: observer.stream)
        actuator.onClosed = { [weak self] in self?.overlay.play(.closed($0, small: false)) }
        actuator.showPointer = { [weak self] in self?.overlay.movePointer($0, $1) }
        input.onStop = { [weak self] in self?.stop() }
        input.onPointer = { [weak self] in self?.overlay.pointerMoved() }
        applySettings()
    }

    var running: Bool { phase != .idle }

    func applySettings() {
        actuator.speed = settings.speed
        let blocked = Safety.alwaysBlocked.union(settings.blocked)
        actuator.blocked = blocked
        if observer.blocked != blocked {
            observer.blocked = blocked
            newConversation()
        }
        if let preparedPictures, preparedPictures != settings.pictures {
            // A server could otherwise replay previously attached images with the next text-only request.
            newConversation()
        }
        if running, providerConfig != nil, providerConfig != settings.config() { stop() }
        if teaching != settings.guide {
            teaching = settings.guide
            if usingModel, running, phase != .suspended {
                interrupt()
                launch(continuing: true)
            }
        }
    }

    // MARK: Conversation

    /// Opens the screen feed and the model connection before they are needed.
    func warm() {
        input.start()
        Task { await observer.warm() }
        if !running { Task { try? await prepare() } }
    }

    private func prepare() async throws {
        let config = settings.config(), prompt = settings.systemPrompt
        if provider == nil || providerConfig != config || preparedPrompt != prompt {
            discardProvider()
            let model = config.make()
            provider = model
            providerConfig = config
            preparedPrompt = prompt
            preparedPictures = settings.pictures
            preparation = Task {
                try await model.begin(system: prompt)
                return await ModelCatalog.seesImages(config)
            }
        }
        guard let model = provider, let pending = preparation else { return }
        do {
            let vision = try await pending.value
            guard provider === model else { throw CancellationError() }
            seesImages = vision
        } catch {
            if provider === model { discardProvider() }
            throw error
        }
    }

    private func discardProvider() {
        preparation?.cancel()
        preparation = nil
        if let old = provider { Task { await old.shutdown() } }
        provider = nil
        providerConfig = nil
        preparedPictures = nil
        preparedPrompt = ""
        lastMap = nil
    }

    func newConversation() {
        stop()
        discardProvider()
        observer.ax.reset()
        observer.endRequest()
        overlay.clear()
        log = []
        message = ""
        isError = false
        timing = nil
        turns = 0
        picturesSent = 0
        goal = ""
    }

    /// Puts away an answer that has been read, so it does not come back while the next request is spoken.
    func dismiss() { if !running, !message.isEmpty { message = ""; isError = false } }

    /// What the user may have said, when it came through the microphone.
    private var spoken = ""

    /// Names on the screen and running apps, which the recognizer would otherwise have to guess at.
    func names() async -> [String] {
        var out = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap(\.localizedName)
        if !running, AXReader.allowed {
            let now = await observer.observe()
            if !now.isPrivate {
                out.append(now.map.window)
                out += now.map.elements.filter { $0.role != "password" }.map(\.label)
            }
        }
        var seen = Set<String>()
        return Array(out.filter { (3...40).contains($0.count) && $0.split(separator: " ").count <= 5 && seen.insert($0).inserted }.prefix(150))
    }

    func submit(_ heard: Heard) {
        submit(heard.text, spoken: Prompt.spoken(also: heard.others))
        for other in heard.others { record("Also heard as", other) }
    }

    func submit(_ raw: String, spoken: String = "") {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let t = text.lowercased().trimmingCharacters(in: .punctuationCharacters)
        if Instant.parse(text) == .stop { stop(); return }
        if let journal, settings.journal, let said = Journal.feedback(in: text) {
            journal.add("⚑ FEEDBACK", said)
            // While it works, “that was wrong” is also a correction, so it carries on to the model below.
            if !running || t.hasPrefix("feedback") { note("Feedback saved"); return }
        } else if running { record("You said", text) } else {
            let model = settings.model.isEmpty ? settings.defaultModelName : settings.model
            let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
            if settings.journal {
                journal?.begin(text, about: "In \(observer.target?.localizedName ?? "no app") · \(settings.provider.title), \(model) · Tandem \(version)")
            }
        }
        if ["teach me instead", "show me how instead", "turn on teaching mode", "turn off teaching mode"].contains(t) {
            settings.guide = t != "turn off teaching mode"
            applySettings()
            if !running { message = settings.guide ? "Teaching mode is on." : "Teaching mode is off." }
            return
        }
        let which = askedModel
        askedModel = false
        switch Aside.parse(text, asked: which) {
        case .hide: onHide(); return
        case .chat: onChat(); return
        case .model(let name): chooseModel(name); return
        case .takeOver where settings.guide && decision == nil: takeOver(); return
        case .takeOver, nil: break
        }
        // Nothing can be done with “close the”, and the rest usually follows as its own request.
        if !spoken.isEmpty, !running, !asking, ["sketch", "draw"].contains(t) { note("Didn’t catch the end of that"); return }
        if !spoken.isEmpty, !running, ["the", "my", "a", "to"].contains(t.split(separator: " ").last ?? ""), t.split(separator: " ").count <= 2 {
            note("Didn’t catch the end of that")
            return
        }
        if running, ["pause", "hold on", "wait", "pause task"].contains(t) { pause(); return }
        if phase == .suspended, ["continue", "resume", "resume task"].contains(t) { resume(); return }
        if decision != nil {
            // Drawing can be undone, so “oh my, yeah, go ahead” is a yes there. Anything else needs a plain one.
            let answer = Aside.consent(text, lenient: mildDecision)
            decide(answer == true)
            if answer != nil { return }
        }
        self.spoken = spoken
        let plan = Instant.plan(text, drawing: !overlay.isEmpty) { Apps.find($0) != nil }
        if running, usingModel {
            // “…and then bold it” joins the queue. The step in hand carries on.
            if phase != .suspended, plan == nil, ["and ", "then ", "also ", "after that", "when you're done", "next "].contains(where: { t.hasPrefix($0) }) {
                additions.append(text + spoken)
                goal += "\nUSER: " + text
                return
            }
            interrupt()
            if let plan {
                goal += "\nUSER: \(text) (already done; carry on with the task only if it is still wanted)"
                launch(continuing: true, plan: plan)
                return
            }
            goal += "\nUSER: " + text + spoken
            launch(continuing: true)
        } else {
            if running { interrupt() }
            goal = text
            drawingIn = nil
            started = CFAbsoluteTimeGetCurrent()
            log = []
            timing = Timing()
            turns = 0
            picturesSent = 0
            usingModel = false
            additions = []
            launch(continuing: false, plan: plan)
        }
    }

    /// “Do it for me”: teaching ends and the last request is carried out.
    private func takeOver() {
        let last = goal, working = running
        settings.guide = false
        if working {
            applySettings()
            if phase == .suspended { resume() } else if !usingModel { stop(); submit(last) }
        } else {
            applySettings()
            if last.isEmpty { answer("OK, I’ll do things for you from now on.") } else { submit(last) }
        }
    }

    private func chooseModel(_ name: String?) {
        if settings.catalog[settings.provider.rawValue] == nil { Task { try? await settings.loadCatalog() } }
        let offered = settings.modelChoices.filter { !$0.id.isEmpty }
        guard let name else {
            askedModel = true
            let few = offered.prefix(4).map { $0.title.components(separatedBy: " (")[0] }
            answer(few.isEmpty ? "Which model?" : "Which one: \(few.joined(separator: ", "))?")
            return
        }
        guard let found = offered.first(where: { $0.id.lowercased() == name }) ?? offered.first(where: { $0.id.lowercased().contains(name) || $0.title.lowercased().contains(name) }) else {
            answer("I can’t find a model called \(name) in \(settings.provider.title).")
            return
        }
        settings.model = found.id
        answer("Now using \(found.title.components(separatedBy: " (")[0]).")
    }

    /// Something Tandem says by itself, without a model.
    private func answer(_ text: String) {
        if running { note(text); return }
        message = ""
        isError = false
        message = text
        speak(text)
    }

    private func launch(continuing: Bool, plan: [Instant.Action]? = nil) {
        runID += 1
        let id = runID, previous = drain
        message = ""
        asking = false
        aside = ""
        watchStatus = ""
        isError = false
        declined = false
        phase = .thinking
        if !input.active { input.active = true }
        if plan != nil { overlay.controls = [] }
        task = Task {
            await previous?.value
            guard id == runID, !Task.isCancelled else { return }
            drain = nil
            observedRevision = input.revision
            do { try await run(goal, continuing: continuing, plan: plan) } catch is CancellationError {} catch {
                if id == runID { isError = true; message = error.localizedDescription }
            }
            if id == runID { 
                finish()
                if settings.guide { note("Say “do it for me” and I will") }
                else if message.isEmpty, let last = log.last { note(last.text) }
            }
        }
    }

    /// Cancel sleepers, the response stream and any pending approval. A replacement waits for
    /// key-up / mouse-up and provider cancellation before it starts a new turn.
    private func interrupt() {
        pageLoading = false
        overlay.endSketch()
        runID += 1
        let old = task, model = provider, previous = drain
        old?.cancel()
        task = nil
        decide(false)
        drain = Task {
            await previous?.value
            await model?.cancel()
            await old?.value
        }
        lastMap = nil
        watchStatus = ""
        overlay.model.working = nil
        overlay.model.pointer = nil
        observer.stream.recording = false
    }

    var canPause: Bool { usingModel || !watchStatus.isEmpty }

    func pause() {
        guard running, phase != .suspended, canPause else { return }
        record("Paused")
        interrupt()
        phase = .suspended
    }

    func resume() {
        guard phase == .suspended else { return }
        launch(continuing: usingModel)
    }

    private func finish() {
        overlay.endSteps()
        phase = .idle
        input.active = false
        observer.endRequest()
        watchStatus = ""
        overlay.model.working = nil
        if timing != nil { timing!.total = elapsed() }
        if let t = timing {
            record("Finished", "screen \(t.screen) ms, first word \(t.firstWord) ms, first action \(t.firstAction) ms, total \(t.total) ms, \(turns) model turns, \(picturesSent) pictures")
        }
        task = nil
    }

    func stop() {
        onStop()
        overlay.model.grid = nil
        overlay.clearNumbers()
        guard running else { return }
        record("Stopped by you")
        interrupt()
        message = ""
        isError = false
        finish()
        note("Stopped")
    }

    private func record(_ kind: String, _ text: String = "") {
        if settings.journal { journal?.add(kind, text) }
    }

    private func note(_ text: String) {
        aside = text
        asideEnds?.cancel()
        asideEnds = Task { try? await Task.sleep(for: .seconds(4)); if !Task.isCancelled { aside = "" } }
    }

    func decide(_ yes: Bool) {
        approval = nil
        if decision != nil { record(yes ? "You approved" : "Not approved") }
        decision?.resume(returning: yes)
        decision = nil
    }

    private func elapsed() -> Int { Int((CFAbsoluteTimeGetCurrent() - started) * 1000) }

    // MARK: The loop

    private static let clock: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "EEE d MMM yyyy HH:mm:ss"
        return f
    }()

    private enum Next { case proceed, look, finished }

    private func run(_ request: String, continuing: Bool, plan: [Instant.Action]? = nil) async throws {
        if !AXReader.allowed || !ScreenStream.allowed {
            throw ProviderError("Tandem needs Accessibility and Screen Recording. Open Settings › Permissions.")
        }
        if let plan {
            var all = true
            for step in plan {
                guard await perform(step) else { all = false; break }
                try Task.checkCancellation()
                // Declined, or something went wrong: say so rather than press on.
                if declined || isError { return }
                await pageSettled()
            }
            if all, !continuing { return }
        }
        try Task.checkCancellation()
        usingModel = true
        try await prepare()
        try Task.checkCancellation()
        observer.stream.recording = settings.pictures != .never && seesImages
        overlay.settle()
        corrected = false
        var note = "USER: \(request)" + (continuing ? "" : spoken)
        if !continuing, !log.isEmpty { note += "\nALREADY DONE, do not repeat: " + log.map(\.text).joined(separator: "; ") }
        if let shown = overlay.shown { note += "\n" + shown }
        if continuing {
            let history = log.suffix(12).map { ($0.failed ? "Interrupted or failed: " : "Attempted: ") + $0.text }
            note += "\nResuming after interruption. Follow the latest correction. Inspect what succeeded before continuing. Do not repeat completed actions.\n" + history.joined(separator: "\n")
        }
        var wantPicture = settings.pictures == .always, readText = false
        // What to show the model next: how far back to go, and in how many frames.
        var since = CFAbsoluteTimeGetCurrent(), burst = false, watched = false
        var steps = 0
        /// Once it has asked to see an app, it gets to see it until it moves to another.
        var eyesOn = ""
        var recent: [String] = [], actions: [String] = [], silent = 0, blanks = 0

        for step in 0... {
            try Task.checkCancellation()
            // Waiting for something to happen is not getting lost.
            if !watched { steps += 1 }
            if steps > 300 { break }
            phase = .thinking
            let t = CFAbsoluteTimeGetCurrent()
            await pageSettled()
            observedRevision = input.revision
            var now = await observer.observe(forceText: readText)
            try Task.checkCancellation()
            guard observer.target?.processIdentifier == now.pid else { lastMap = nil; continue }
            if settings.provider.isLocal { now.map = now.map.trimmed(to: 110, for: goal) }
            if step == 0 && !continuing { timing?.screen = Int((CFAbsoluteTimeGetCurrent() - t) * 1000) }
            if now.isPrivate {
                throw ProviderError("\(now.map.app) is on the private list, so Tandem will not look at it or use it.")
            }
            let looked = CFAbsoluteTimeGetCurrent()
            onWhiteboard = Whiteboard.isOne(app: now.map.app, window: now.map.window)
            if step == 0, onWhiteboard { note += "\n" + Whiteboard.note }
            overlay.model.working = settings.guide ? nil : now.map.display
            // Anything bigger is a page or a list, not something to press.
            let most = now.map.display.width * now.map.display.height * 0.04
            overlay.controls = now.map.elements.filter { !["text", "image"].contains($0.role) && $0.frame.width * $0.frame.height < most }.map(\.frame)
            guard let provider else { return }

            if wantPicture, settings.pictures == .automatic { eyesOn = now.map.bundleID }
            if eyesOn == now.map.bundleID, !eyesOn.isEmpty { now.needsEyes = true }
            let picture = settings.pictures != .never && seesImages && (wantPicture || watched || now.needsEyes)
            var images: [Data] = []
            let camera = observer.stream, wanted = now.map.size
            // Squeezing a picture takes a few frames, which is long enough to see a drawing stutter.
            if picture, let current = await Task.detached(priority: .userInitiated, operation: { camera.jpeg(size: wanted) }).value {
                let local = settings.provider.isLocal
                images = observer.stream.frames(since: since, limit: burst ? (local ? 3 : 6) : (local ? 1 : 3)) + [current]
                if images.count > 1 { note += String(format: "\nPICTURES: %d, from the last %.1f seconds.", images.count, CFAbsoluteTimeGetCurrent() - since) }
                if now.needsEyes { note += "\nWhat you see in the picture has no number. Point at it with x,y,w,h from the last picture." }
            }
            if wantPicture, images.isEmpty, settings.pictures != .always { note += "\nNo picture is available; the text on the screen was read instead." }
            since = CFAbsoluteTimeGetCurrent()
            now.seen = images.isEmpty ? nil : since
            burst = false
            watched = false
            let map = await provider.takeForgotten() ? now.map.describe() : now.map.describe(since: lastMap)
            try Task.checkCancellation()
            guard observer.target?.processIdentifier == now.pid, !observer.blocked.contains(now.map.bundleID) else { continue }
            lastMap = now.map
            if !additions.isEmpty {
                note += additions.map { "\nUSER, just now: \($0)" }.joined()
                additions = []
            }
            // Repeating an action is only a problem when the screen did not change in between.
            let fullMap = now.map.describe()
            let screen = fullMap.hashValue
            wantPicture = settings.pictures == .always
            readText = false

            var raw = ""
            // Runs when the turn ends for any reason, so an interrupted reply is written down too.
            defer { if !raw.isEmpty { record("Model wrote", raw) } }
            var parser = CommandStream(), notes: [String] = [], next = Next.proceed, acted = 0, moved = false, elsewhere = false
            trace?("\n>>> \(note)\n[\(images.count) pictures, \(images.reduce(0) { $0 + $1.count } / 1024) KB]\n\(map)\n<<< ")
            let asked = CFAbsoluteTimeGetCurrent()
            var heard = 0.0
            turns += 1
            picturesSent += images.count
            let mode = settings.guide
                ? Prompt.teaching
                : "TEACHING MODE OFF. Follow the user's request."
            let preamble = "\(note)\n\(mode)\nTIME \(Self.clock.string(from: Date()))\n"
            let stream = try await provider.stream(Turn(text: preamble + map, images: images,
                                                        fullText: map == fullMap ? nil : preamble + fullMap))

            // Models like to announce what they made of a request, or to work things out on the page. Loose lines
            // are only worth showing when they turn out to be the whole answer.
            var remarks: [String] = [], busy = false, previous: Command?
            func take(_ commands: [Command]) async throws {
                for c in commands where next == .proceed {
                    if case .prose(let s) = c { remarks.append(s); acted += 1; continue }
                    // “What would you like?” does not need asking twice.
                    if case .say(let s) = previous, s.hasSuffix("?") {
                        if case .ask = c { asking = true; next = .finished; continue }
                    }
                    // The same goes for an answer followed by a shorter version of itself.
                    if case .say(let s) = previous, case .done(let d) = c, s.hasSuffix("?") || s.count >= d.count { next = .finished; continue }
                    previous = c
                    // An answer followed by a shorter summary of itself: the answer is what was asked for.
                    if case .done(let s) = c, !busy, !remarks.isEmpty, remarks.joined().count > s.count {
                        next = await execute(.done(remarks.joined(separator: " ")), now, &notes)
                        continue
                    }
                    busy = true
                    try Task.checkCancellation()
                    if timing?.firstAction == 0 { timing?.firstAction = elapsed() }
                    switch c {
                    // A burst starts now; anything earlier would only distract from it.
                    case .look(let s): wantPicture = true; readText = s == 0; if s > 0 { burst = true; since = CFAbsoluteTimeGetCurrent() }
                    case .watch, .awaitText: watched = true
                    default: break
                    }
                    acted += 1
                    if c.controlsMac { moved = true }
                    // The app or page changed earlier in this reply. Its numbers are gone, but keys, menus and links still make sense.
                    if elsewhere, c.controlsMac {
                        guard c.aimless else { next = .look; break }
                        await pageSettled()
                        now = await observer.glance()
                    }
                    next = await execute(c, now, &notes)
                    switch c { case .open, .url, .quit: elsewhere = true; overlay.controls = []; default: break }
                    if c.controlsMac { recent.append("\(c)|\(screen)"); actions.append("\(c)") }
                }
            }
            try Task.checkCancellation()
            for try await delta in stream {
                try Task.checkCancellation()
                if timing?.firstWord == 0 { timing?.firstWord = elapsed() }
                if heard == 0 { heard = CFAbsoluteTimeGetCurrent() }
                trace?(delta)
                raw += delta
                try await take(parser.feed(delta))
                if next != .proceed { break }
            }
            let answered = CFAbsoluteTimeGetCurrent()
            if next == .proceed { try await take(parser.finish()) } else { await provider.cancel() }
            if next == .proceed, !busy, !remarks.isEmpty { next = await execute(.say(remarks.joined(separator: " ")), now, &notes) }
            if !overlay.endSketch(), !Task.isCancelled, blanks < 2 {
                // Small models sometimes stop after naming the picture.
                blanks += 1
                next = .look
                notes.append("The sketch is empty. Write the sketch line again, then every colour, oval, area and line of the picture, then done, in this reply.")
            }
            try Task.checkCancellation()
            trace?(String(format: "\n[ms: look %.0f, prepare %.0f, first word %.0f, rest %.0f, act %.0f]", (looked - t) * 1000, (asked - looked) * 1000,
                          (heard - asked) * 1000, (answered - heard) * 1000, (CFAbsoluteTimeGetCurrent() - answered) * 1000))

            if next == .finished { if additions.isEmpty || declined { return } else { next = .look } }
            if acted == 0 {
                silent += 1
                if silent > 1 { throw ProviderError("The model did not give any instructions. Try another model.") }
                notes.append("No command was given. Reply with commands, or done.")
            } else {
                silent = 0
                // Only talked or drew, and did not ask to see more: the request has been answered.
                if next == .proceed, !moved, notes.isEmpty, additions.isEmpty { return }
            }
            if recent.suffix(3).count == 3, Set(recent.suffix(3)).count == 1 {
                notes.append("You have repeated the same action three times. Try something else or ask.")
                if recent.suffix(6).count == 6, Set(recent.suffix(6)).count == 1 { throw ProviderError("Stopped: the same step kept repeating.") }
            }
            if actions.last?.hasPrefix("click") == true, actions.suffix(5).count == 5, Set(actions.suffix(5)).count == 1 {
                throw ProviderError("Stopped: the same control was clicked five times in a row.")
            }
            // Something that never stops moving would only be seen late.
            if !watched, !burst { await observer.stream.settle(quiet: 0.05, limit: now.needsEyes ? 0.3 : 0.45) }
            for n in notes where !n.hasPrefix("FAILED") { record("Told the model", n) }
            // Small models lose track of multi-step work without a reminder of what is already done.
            let done = log.filter { !$0.failed }.suffix(12).map(\.text).joined(separator: "; ")
            note = (notes + ["TASK: \(goal)", done.isEmpty ? "" : "ALREADY DONE, do not repeat: \(done)",
                             "Continue with the next step, or say done."]).filter { !$0.isEmpty }.joined(separator: "\n")
        }
        throw ProviderError("Stopped after 300 steps without finishing.")
    }

    private func perform(_ action: Instant.Action) async -> Bool {
        var notes: [String] = []
        declined = false
        func all(_ commands: [Command], _ now: Observation) async {
            guard !Task.isCancelled else { return }
            if settings.guide, commands.contains(where: \.controlsMac) {
                var step = commands.map(\.summary).joined(separator: ", then ")
                if case .click(let target, _) = commands.first {
                    _ = await execute(.mark(.arrow, target, "Click here"), now, &notes)
                    guard !Task.isCancelled else { return }
                    step = "Click the marked control."
                }
                message = step + (step.hasSuffix(".") ? "" : ".") + " I’m only showing you how. Say “do it for me” and I will."
                speak(message)
                return
            }
            for c in commands { if await execute(c, now, &notes) != .proceed { break } }
            guard !Task.isCancelled else { return }
            if declined { message = "Not done." } else if let n = notes.last { isError = true; message = n }
        }
        lastMap = nil
        switch action {
        case .stop: return true
        case .grid(let operation):
            if operation == .hide { overlay.model.grid = nil; message = "Grid closed."; return true }
            let now = await observer.observe(forceText: true)
            guard !Task.isCancelled else { return true }
            guard !now.isPrivate, let area = now.windowFrame?.intersection(now.map.display), !area.isEmpty else {
                overlay.model.grid = nil
                message = "Open a visible, non-private window first."
                return true
            }
            if operation == .show {
                overlay.clearNumbers()
                gridPID = now.pid
                gridPath = [area]
                overlay.model.grid = area
            }
            guard let grid = overlay.model.grid, gridPID == now.pid, gridPath.first == area else {
                overlay.model.grid = nil
                message = "Say “show grid” in the current window first."
                return true
            }
            switch operation {
            case .show, .hide: break
            case .back:
                if gridPath.count > 1 { gridPath.removeLast() }
                overlay.model.grid = gridPath.last
            case .zoom(let n):
                guard let cell = Instant.cell(n, in: grid), min(cell.width, cell.height) >= 54 else {
                    message = "At the smallest grid. Say “click grid \(n)” or “grid back”."
                    return true
                }
                gridPath.append(cell)
                overlay.model.grid = cell
            case .click(let n, let kind):
                guard let cell = Instant.cell(n, in: grid) else { return true }
                overlay.model.grid = nil
                let p = now.map.toModel(CGPoint(x: cell.midX, y: cell.midY))
                await all([.click(.point(p), kind)], now)
                return true
            }
            message = "Say “grid four” to zoom, “click grid four” to click, or “grid back”."
        case .openApp(let name):
            guard Apps.find(name) != nil else { return false }
            await all([.open(name)], await observer.glance())
        case .quitApp(let name):
            guard Apps.find(name) != nil else { return false }
            await all([.quit(name)], await observer.glance())
        case .watchText(let phrase):
            guard let app = observer.target, !observer.blocked.contains(app.bundleIdentifier ?? "") else {
                message = "Open an app outside the private list first."
                return true
            }
            let pid = app.processIdentifier
            phase = .watching
            watchStatus = "Watching locally for “\(phrase)”"
            timing?.firstAction = elapsed()
            let hit = await observer.waitForText(phrase, timeout: 600, pid: pid)
            guard !Task.isCancelled else { return true }
            if let (_, element) = hit {
                overlay.add(.box, at: element.frame, anchor: element.id, text: "Found it")
                message = "Found “\(phrase)” in \(app.localizedName ?? "the front app")."
                NSSound(named: "Glass")?.play()
                speak(message)
            } else {
                message = observer.target?.processIdentifier == pid ? "No match in 10 minutes." : "Stopped watching because you switched apps."
            }
        case .showNumbers:
            let now = await observer.observe()
            guard !Task.isCancelled else { return true }
            if now.isPrivate { message = "This app is private."; return true }
            overlay.numbers(now.map)
            message = overlay.model.numbers.isEmpty ? "No controls found. Try “show grid”." : "Say “click” or “circle” followed by a number."
        case .clickLabel(let label), .markLabel(_, let label):
            if overlay.model.grid != nil, case .clickLabel = action, let n = Instant.cellNumber(label) {
                return await perform(.grid(.click(n, .single)))
            }
            let now = await observer.observe()
            guard !Task.isCancelled else { return true }
            guard !now.isPrivate else { message = "This app is private."; return true }
            let kind: MarkKind?
            if case .markLabel(let mark, _) = action { kind = mark } else { kind = nil }
            let hits: [ScreenElement]
            if let n = Int(label) ?? Instant.cellNumber(label), !overlay.model.numbers.isEmpty {
                guard overlay.model.numbers.contains(where: { $0.id == n }), let hit = now.map.element(n) else {
                    overlay.clearNumbers()
                    message = "That number is no longer visible. Ask for numbers again."
                    return true
                }
                hits = [hit]
            } else {
                func bare(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber || $0 == " " }.trimmingCharacters(in: .whitespaces) }
                let want = bare(label)
                let usable = now.map.elements.filter { kind != nil || !["text", "image"].contains($0.role) }
                let exact = usable.filter { $0.label.lowercased() == label || (!want.isEmpty && bare($0.label) == want) }
                // “click export” finds “Export as PDF…” when nothing else could be meant.
                let near = exact.isEmpty && want.count > 2 ? usable.filter { bare($0.label).hasPrefix(want + " ") } : []
                hits = exact.isEmpty ? (near.count == 1 ? near : []) : exact
            }
            guard let hit = hits.first else { return false }
            if hits.count > 1 {
                overlay.showChoices(hits)
                message = "Which one? Say “\(kind?.rawValue ?? "click")” followed by its number."
                speak(message)
                return true
            }
            overlay.clearNumbers()
            let target = Target.element(hit.id)
            if let kind { await all([.mark(kind, target, "")], now) }
            else { await all([.click(target, .single)], now) }
        case .run(let commands):
            if commands == [.clear] { overlay.clear(); return true }
            let now = await observer.glance()
            guard !Task.isCancelled else { return true }
            if now.isPrivate { message = "This app is private."; return true }
            await all(commands, now)
            if !Task.isCancelled { overlay.clearNumbers() }
        }
        if !Task.isCancelled, timing?.firstAction == 0 { timing?.firstAction = elapsed() }
        return true
    }

    // MARK: Executing

    private func execute(_ c: Command, _ now: Observation, _ notes: inout [String]) async -> Next {
        guard !Task.isCancelled else { return .finished }
        if c.floats, onWhiteboard, !corrected, Whiteboard.meant(by: goal) {
            corrected = true
            notes.append("Not drawn: that would only float above the whiteboard. They want it on the whiteboard itself. " + Whiteboard.note)
            return .look
        }
        // A picture already on show is carried on with, rather than drawn over the screen at large.
        switch c {
        case .line(let p), .area(let p): overlay.resume(p)
        case .mark(let kind, .rect(let r), _) where !kind.points: overlay.resume([r.origin, CGPoint(x: r.maxX, y: r.maxY)])
        case .mark(let kind, .point(let p), _) where !kind.points: overlay.resume([p])
        case .link: overlay.resume([.zero])
        default: break
        }
        switch c {
        case .say(let s), .prose(let s): message = s; speak(s); return .proceed
        case .done(let s):
            // The picture speaks for itself. “Here’s a cat” beside a cat is clutter.
            let opening = s.lowercased().replacingOccurrences(of: "’", with: "'")
            let filler = overlay.sketching && s.count < 100 && ["here's", "here is", "drew ", "i drew", "a ", "done"].contains { opening.hasPrefix($0) }
            if !s.isEmpty, !filler { message = s; speak(s) }
            return .finished
        case .ask(let s): asking = true; message = s; speak(s); return .finished
        case .remember(let s):
            guard s.count <= 500 else { notes.append("Please shorten the memory to 500 characters."); return .look }
            if !settings.memory.contains(s) {
                guard await approve(.confirm("Remember “\(s)” for future conversations?"), "", .init(bundleID: "")),
                      !Task.isCancelled else { return .finished }
                settings.memory.append(s)
                phase = .thinking
            }
            log.append(Entry(text: c.summary))
            return .proceed
        case .look(let s):
            if s > 0 { phase = .watching; try? await Task.sleep(for: .seconds(s)) }
            return .look
        case .wait(let s): try? await Task.sleep(for: .seconds(s)); return .look
        case .display(let n):
            guard await approve(.confirm("Look at all visible windows on display \(n) for this task?"), "", .init(bundleID: "")),
                  !Task.isCancelled else { return .finished }
            if !observer.choose(display: n) { notes.append("There is no display \(n).") }
            return .look
        case .awaitText(let phrase, let timeout):
            phase = .watching
            watchStatus = "Watching locally for “\(phrase)”"
            let match = await observer.waitForText(phrase, timeout: timeout, pid: now.pid)
            guard !Task.isCancelled else { return .finished }
            watchStatus = ""
            notes.append(match != nil ? "Text appeared. Verify on the new screen." : "Text not found before timeout or app switch.")
            return .look
        case .watch(let s, let pace):
            phase = .watching
            let start = CFAbsoluteTimeGetCurrent()
            if settings.guide {
                // A video or an advert changes the screen all the time. Only the person clicking or typing means the step was tried.
                let before = input.interaction
                while input.interaction == before, CFAbsoluteTimeGetCurrent() - start < max(s, 60), !Task.isCancelled { try? await Task.sleep(for: .milliseconds(80)) }
                while input.busy, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(80)) }
                await observer.stream.settle(quiet: 0.1, limit: 0.6)
                notes.append(input.interaction != before ? "The user clicked or typed. If that did the step, clear and show the next one."
                    : "The user has not done it yet. Reply only with watch 600, and do not say or draw it again.")
                return .look
            }
            // Let what Tandem just did finish appearing, and never ask faster than answers are useful.
            let before = observer.stream.changeCount
            try? await Task.sleep(for: .seconds(min(s, max(pace, 0.12))))
            let left = s - (CFAbsoluteTimeGetCurrent() - start)
            var changed = observer.stream.changeCount != before
            if !changed { changed = await observer.stream.waitForChange(limit: max(left, 0)) }
            // Let them finish what they are doing, but they may well be working while this waits.
            for _ in 0..<30 where input.busy && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(100)) }
            notes.append(changed ? "The screen changed." : "Nothing changed while watching.")
            return .look
        case .clear: overlay.clear(); return .proceed
        case .big(let s): overlay.big(s, in: stage(now)); return .proceed
        case .pin(let name, let place, let s): overlay.pin(name, place, s, in: stage(now)); return .proceed
        case .pause(let s): try? await Task.sleep(for: .seconds(s)); return .proceed
        case .count(let beats):
            phase = .watching
            for b in beats where !Task.isCancelled {
                overlay.big(b, in: stage(now))
                try? await Task.sleep(for: .milliseconds(650))
            }
            return .proceed
        case .pick(let options):
            let choice = options.randomElement()!
            overlay.big(choice, in: stage(now), hold: 3)
            notes.append("PICKED: \(choice)")
            return .proceed
        case .timer(let s, let name): overlay.timer(s, name, in: stage(now)); return .proceed
        case .pen(let w): overlay.width = w; return .proceed
        case .color(let a, let b):
            overlay.color(a, b)
            return .proceed
        case .board(let title):
            overlay.endSketch()
            await overlay.board(title, in: stage(now))
            return .proceed
        case .flow(let names, let kind):
            if overlay.model.board == nil { await overlay.board("", in: stage(now)) }
            overlay.flow(names, kind)
            return .proceed
        case .chart(let data, let bars):
            if overlay.model.board == nil { overlay.endSketch(); await overlay.board("", in: stage(now)) }
            overlay.chart(data, bars: bars)
            return .proceed
        case .figure(let f):
            if overlay.model.board == nil { overlay.endSketch(); await overlay.board("", in: stage(now)) }
            overlay.figure(f)
            return .proceed
        case .cells(let rows):
            if overlay.model.board == nil { overlay.endSketch(); await overlay.board("", in: stage(now)) }
            overlay.cells(rows)
            return .proceed
        case .link(let a, let b, let text): overlay.link(a, b, text); return .proceed
        case .card(let place, let lines): overlay.card(place, lines, in: stage(now)); return .proceed
        case .sketch(let name): await overlay.sketch(name, in: stage(now)); return .proceed
        case .area(let points): overlay.line(points.map { overlay.place($0, now.map) }, filled: true); return .proceed
        case .connect(let a, let b, let text):
            func find(_ t: Target) async -> CGRect? {
                if overlay.sketching {
                    if case .rect(let r) = t { return overlay.place(r, now.map) }
                    if case .point(let p) = t { return CGRect(origin: overlay.place(p, now.map), size: .zero) }
                }
                return await actuator.locate(t, in: now.map)
            }
            guard let from = await find(a), let to = await find(b) else { return .proceed }
            overlay.connect(from, to, text)
            return .proceed
        case .line(let points): overlay.line(points.map { overlay.place($0, now.map) }); return .proceed
        case .mark(let kind, let target, let text):
            // Something with a number is on the screen, so the sketch is over.
            if case .element = target { overlay.endSketch() }
            var found: CGRect?
            switch target {
            case .rect(let r) where overlay.sketching: found = overlay.place(r, now.map)
            case .point(let p) where overlay.sketching: found = CGRect(origin: overlay.place(p, now.map), size: .zero)
            default: found = await actuator.locate(target, in: now.map)
            }
            guard var r = found else {
                notes.append("Could not draw: that element is gone.")
                return .look
            }
            guard !Task.isCancelled else { return .finished }
            if case .point = target, kind.points { r = r.insetBy(dx: -22, dy: -22) }
            var anchor: Int?
            if case .element(let id) = target { anchor = id }
            overlay.teaching = settings.guide
            overlay.add(kind, at: r, anchor: anchor, text: text, seen: now.seen)
            return .proceed
        default: break
        }

        if settings.guide, c.controlsMac {
            notes.append("Teaching mode is on: draw the step and use watch instead of doing it.")
            return .look
        }
        // The person always wins. If they used the Mac, look again before doing anything.
        let free = c.independent
        let yielded = free ? false : await waitForUser()
        // A command that needed no thinking was said this moment. Letting go of the talk key is not a change of mind.
        let instant = !usingModel
        if free || instant { observedRevision = input.revision }
        if c.usesPointer { for _ in 0..<40 where input.moving && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(50)) } }
        if yielded && !instant || input.revision != observedRevision {
            notes.append("The user used the Mac just now, so the screen may be different. “\(c.summary)” was not done.")
            return .look
        }
        let front = observer.target
        if let id = front?.bundleIdentifier, observer.blocked.contains(id) {
            notes.append("\(front?.localizedName ?? "This app") is private and cannot be used.")
            return .look
        }
        guard let pid = front?.processIdentifier, free || pid == now.pid else {
            notes.append("The front app changed. This command did not run. Check the current screen.")
            return .look
        }
        var named: String?
        if case .open(let name) = c { named = name } else if case .quit(let name) = c { named = name }
        if let name = named, let url = Apps.find(name), let id = Bundle(url: url)?.bundleIdentifier,
           observer.blocked.contains(id) {
            notes.append("This app is private and cannot be opened or closed by Tandem.")
            return .look
        }

        // Resolve movement before the safety check. The click must use the same point we reviewed.
        let c = await tracked(c, now)
        let focus = await observer.ax.focus(pid: pid)
        let context = Safety.Context(bundleID: front?.bundleIdentifier ?? "", window: now.map.window,
                                     targetLabel: await label(of: c, now.map), focusedLabel: focus.label)
        guard !Task.isCancelled, free || (input.revision == observedRevision && observer.target?.processIdentifier == pid) else { return .look }
        var draws = false, sending = false
        if case .stroke = c { draws = true }
        let mayDraw = draws && !settings.confirmAll && drawingIn == context.bundleID + context.window
        if !mayDraw, let reason = Safety.reason(for: c, in: context) ?? (settings.confirmAll ? "continue" : nil) {
            mildDecision = draws
            sending = reason == Safety.sends
            let interaction = input.interaction
            guard await approve(c, reason, context) else {
                if Task.isCancelled { return .finished }
                declined = true
                message = "Not done."
                return .finished
            }
            if case .confirm = c { phase = .thinking; notes.append("The user approved: \(c.summary)"); return .proceed }
            guard !Task.isCancelled, observer.target?.processIdentifier == pid, input.interaction == interaction,
                  await label(of: c, now.map) == context.targetLabel,
                  await observer.ax.focus(pid: pid).identity == focus.identity,
                  input.interaction == interaction else {
                notes.append("The target changed during review. Check it again and request fresh approval.")
                return .look
            }
            if draws { drawingIn = context.bundleID + context.window }
            observedRevision = input.revision
            input.acceptPointerMovement()
        }
        if Task.isCancelled { return .finished }
        guard !settings.guide || !c.controlsMac, free || (input.revision == observedRevision && observer.target?.processIdentifier == pid),
              !observer.blocked.contains(context.bundleID) else { return .look }
        let revision = observedRevision
        actuator.canContinue = { [weak self] in
            guard let self else { return false }
            if free { return !self.settings.guide }
            return !self.settings.guide && !self.input.busy && !(c.usesPointer && self.input.moving) && self.input.revision == revision
                && self.observer.target?.processIdentifier == pid && !self.observer.blocked.contains(context.bundleID)
        }
        defer { actuator.canContinue = { true } }

        phase = .acting
        let entry = Entry(text: describe(c, context, now.map))
        log.append(entry)
        record("Did", entry.text)
        let button = sending ? await origin(of: c, now.map, focus) : nil
        let outcome = await act(c, now, pid, focus)
        if case .failed(let why) = outcome {
            if let i = log.firstIndex(where: { $0.id == entry.id }) { log[i].failed = true }
            record("Failed", "\(entry.text): \(why)")
            notes.append("FAILED “\(c.summary)”: \(why)")
            return .look
        }
        // Only something that was approved, and that went through.
        if let button { overlay.play(.sent(button)) }
        if settings.speed.pause > 0 { try? await Task.sleep(for: .seconds(settings.speed.pause)) }
        return .proceed
    }

    /// Where pinned cards and big text go: the window in use, or the whole display.
    private func stage(_ now: Observation) -> CGRect {
        guard let r = (Displays.frontWindow(observer.target?.processIdentifier ?? now.pid) ?? now.windowFrame)?.intersection(now.map.display),
              !r.isEmpty else { return now.map.display }
        return r
    }

    private func tracked(_ command: Command, _ now: Observation) async -> Command {
        guard case .click(let target, let kind) = command, now.needsEyes, let seen = now.seen else { return command }
        if case .element = target { return command }
        guard let f = await actuator.locate(target, in: now.map) else { return command }
        let box = f.width < 24 ? CGRect(x: f.midX - 22, y: f.midY - 22, width: 44, height: 44) : f
        guard let there = await observer.stream.follow(box, since: seen)?.rect,
              hypot(there.midX - f.midX, there.midY - f.midY) > 8 else { return command }
        return .click(.point(now.map.toModel(CGPoint(x: there.midX, y: there.midY))), kind)
    }

    private func act(_ c: Command, _ now: Observation, _ pid: pid_t, _ focus: AXReader.Focus) async -> Outcome {
        switch c {
        case .click(let t, let kind):
            let r = await actuator.click(t, kind, in: now.map)
            if r == .ok { await observer.stream.settle(quiet: 0.03, limit: 0.15) }
            return r
        case .hover(let t): return await actuator.hover(t, in: now.map)
        case .drag(let a, let b): return await actuator.drag(a, b, in: now.map)
        case .stroke(let points):
            guard let area = now.windowFrame?.intersection(now.map.display), !area.isEmpty,
                  points.allSatisfy({ CGRect(origin: .zero, size: now.map.size).contains($0) && area.contains(now.map.toScreen($0)) })
            else { return .failed("keep the entire stroke inside the visible canvas window") }
            return await actuator.stroke(points.map(now.map.toScreen))
        case .selectText(let phrase), .replaceText(let phrase, _):
            guard focus.editable, !focus.secure, await keyboardReady(), mayType(pid), actuator.canContinue() else {
                return .failed("focus a non-secure text editor first")
            }
            let selected = await observer.ax.select(phrase, in: pid, expected: focus.identity)
            guard selected == .ok, case .replaceText(_, let text) = c else { return selected }
            guard await observer.ax.focus(pid: pid).identity == focus.identity, mayType(pid), actuator.canContinue() else {
                return .failed("the focused editor changed")
            }
            return await actuator.type(text) { [weak self] in self?.mayType(pid) ?? false }
        case .scroll(let d, let n, let t):
            var p = CGPoint(x: now.map.display.midX, y: now.map.display.midY)
            if let t {
                guard let f = await actuator.locate(t, in: now.map) else { return .failed("the scroll target disappeared") }
                p = CGPoint(x: f.midX, y: f.midY)
            }
            else if let w = now.windowFrame?.intersection(CGDisplayBounds(Displays.holding(now.windowFrame))), !w.isNull {
                p = CGPoint(x: w.midX, y: w.midY)
            }
            return await actuator.scroll(d, n, at: p)
        case .open(let name):
            // “open YouTube” means the site when there is no such app.
            if Apps.find(name) == nil, let site = Instant.sites[name.lowercased()], let url = Safety.safeURL(site) {
                NSWorkspace.shared.open(url)
                pageLoading = true
                return .ok
            }
            return await actuator.open(app: name)
        case .quit(let name): return await actuator.quit(app: name)
        case .media(let key): return actuator.media(key)
        case .url(let text):
            guard let url = Safety.safeURL(text) else { return .failed("only web links can be opened") }
            NSWorkspace.shared.open(url)
            pageLoading = true
            return .ok
        case .menu(let path): return await actuator.menu(path, pid: pid)
        case .key(let k):
            guard !focus.secure, !IsSecureEventInputEnabled() else { return .failed("a password field has the keyboard") }
            guard await keyboardReady(), mayType(pid) else { return .failed("the keyboard was busy") }
            return await actuator.key(k)
        case .hold(let k, let s):
            guard !focus.secure, await keyboardReady(), mayType(pid) else { return .failed("the keyboard is busy or secure") }
            return await actuator.hold(k, s) { [weak self] in self?.mayType(pid) ?? false }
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
            guard ready.editable, mayType(pid), actuator.canContinue() else { return .failed("that field did not take the focus; click it, then use type") }
            if case .element(let id) = t, let ref = observer.ax.element(id), ready.identity != AXKey(element: ref) {
                return .failed("another field has focus")
            }
            guard await actuator.key("cmd+a") == .ok, mayType(pid) else { return .failed("selection interrupted") }
            if s.isEmpty { return await actuator.key("delete") }
            return await actuator.type(s) { [weak self] in self?.mayType(pid) ?? false }
        default: return .ok
        }
    }

    /// Sites fill themselves in after the window stops moving, so ask the page itself.
    private func pageSettled() async {
        guard pageLoading else { return }
        pageLoading = false
        await observer.stream.settle(quiet: 0.15, limit: 0.8)
        let start = CFAbsoluteTimeGetCurrent()
        while CFAbsoluteTimeGetCurrent() - start < 5, !Task.isCancelled, let app = observer.target {
            if observer.blocked.contains(app.bundleIdentifier ?? "") { break }
            // Not a browser after all: nothing to wait for.
            guard let ready = await observer.ax.pageReady(pid: app.processIdentifier) else {
                if CFAbsoluteTimeGetCurrent() - start > 0.6 { break }
                try? await Task.sleep(for: .milliseconds(60))
                continue
            }
            if ready { break }
            try? await Task.sleep(for: .milliseconds(60))
        }
    }

    private func mayType(_ pid: pid_t) -> Bool {
        !Task.isCancelled && !input.busy && !IsSecureEventInputEnabled() && input.revision == observedRevision
            && NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
    }

    /// The app in front is a whiteboard, where drawing can mean on the page itself.
    private var onWhiteboard = false
    /// It has been told once to draw on the page. After that it does as it thinks best.
    private var corrected = false

    private func keyboardReady() async -> Bool {
        for _ in 0..<600 {
            if Task.isCancelled { return false }
            if releaseKeyboard() { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return false
    }

    private func waitForUser() async -> Bool {
        guard !Task.isCancelled, input.busy else { return false }
        phase = .paused
        while input.busy, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(80)) }
        return true
    }

    private func approve(_ c: Command, _ reason: String, _ context: Safety.Context) async -> Bool {
        phase = .approval
        if case .confirm(let s) = c { approval = s }
        else if reason == "continue" { approval = describe(c, context) + "?" }
        else { approval = "\(describe(c, context))? This may \(reason)." }
        record("Asked", approval!)
        speak(approval!)
        return await withCheckedContinuation { decision = $0 }
    }

    /// Where something is sent from: the button, or the end of the field that Return was pressed in.
    private func origin(of c: Command, _ map: ScreenMap, _ focus: AXReader.Focus) async -> CGPoint? {
        if case .click(let target, _) = c { return await actuator.locate(target, in: map).map { CGPoint(x: $0.midX, y: $0.midY) } }
        return focus.frame.flatMap { $0.width > 0 ? CGPoint(x: $0.maxX - 16, y: $0.midY) : nil }
    }

    /// What the target says it is right now, plus what it said when the model looked.
    private func label(of c: Command, _ map: ScreenMap) async -> String {
        let target: Target
        switch c {
        case .click(let t, _), .hover(let t), .fill(let t, _): target = t
        case .drag(_, let b): target = b
        case .stroke(let points):
            guard let end = points.last else { return "" }
            target = .point(end)
        default: return ""
        }
        switch target {
        case .element(let id):
            let known = map.element(id)?.label ?? ""
            guard let ref = observer.ax.element(id) else { return known }
            let live = await observer.ax.perform { ref.text(kAXTitleAttribute) ?? "" }
            return live.isEmpty || live == known ? known : "\(known) \(live)"
        case .point, .rect:
            guard let frame = await actuator.locate(target, in: map), let pid = observer.target?.processIdentifier else { return "" }
            let p = CGPoint(x: frame.midX, y: frame.midY)
            let known = map.element(at: p)?.label ?? ""
            let live = await observer.ax.label(at: p, pid: pid)
            return live.isEmpty ? known : live
        }
    }

    private func describe(_ c: Command, _ context: Safety.Context, _ map: ScreenMap? = nil) -> String {
        guard !context.targetLabel.isEmpty else {
            // “Click #42” means nothing to anyone.
            if case .click(.element(let id), .single) = c, let role = map?.element(id)?.role { return "Click the " + (role == "textarea" || role == "field" ? "text" : role) }
            return c.summary
        }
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
