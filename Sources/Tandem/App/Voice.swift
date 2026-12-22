import AppKit
import AVFoundation
import Speech
import TandemCore

/// Listens and turns speech into requests on the Mac itself. Simple commands fire while you are
/// still finishing the sentence; everything else goes as soon as you pause.
@MainActor
final class Voice: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    @Published private(set) var listening = false
    @Published private(set) var partial = ""
    @Published private(set) var level: Float = 0
    @Published var problem: String?
    var onUtterance: ((Heard) -> Void)?
    /// What is said goes into a message in the chat, and nothing in it is taken as a command.
    @Published private(set) var forChat = false
    private var writes: ((String) -> Void)?
    /// Names worth knowing about right now, such as the ones on the screen.
    var names: @MainActor () async -> [String] = { [] }
    var onCorrection: (() -> Void)?
    /// Development only: sees exactly what the recognizer is given.
    var onAudio: ((AVAudioPCMBuffer) -> Void)?

    /// The audio thread writes here while the main thread swaps ears.
    private final class Feed: @unchecked Sendable {
        private let lock = NSLock()
        private var hear: (@Sendable (AVAudioPCMBuffer) -> Void)?
        private var muted = false
        func use(_ h: (@Sendable (AVAudioPCMBuffer) -> Void)?) { lock.withLock { hear = h } }
        /// Tandem's own voice would otherwise come back in through the microphone.
        func mute(_ on: Bool) { lock.withLock { muted = on } }
        func append(_ b: AVAudioPCMBuffer) { lock.withLock { if !muted { hear?(b) } } }
    }

    private let feed = Feed()
    private lazy var microphone = Microphone(
        onAudio: { [feed, weak self] buffer, loud in
            feed.append(buffer)
            nonisolated(unsafe) let b = buffer
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.arrived(b, loud) } }
        },
        onChange: { [weak self] in DispatchQueue.main.async { MainActor.assumeIsolated { self?.deviceChanged() } } })
    private let recognizer = SFSpeechRecognizer(locale: .current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en_US"))
    private let synth = AVSpeechSynthesizer()
    private var ear: (any Ear)?
    private var modern: Any?
    private var prepared = false
    /// How loud the room is by itself, and when somebody was last louder than that.
    private var room: Float = 0.02
    private var lastVoice = Date.distantPast
    private var pause: Task<Void, Never>?
    private var check: Task<Void, Never>?
    private var round = 0
    private var loudest: Float = 0
    private var starting = false
    private var session = 0
    private var held = false
    private var opened = Date.distantPast
    private var heldWords = ""
    private var releasePending = false
    private var releaseTask: Task<Void, Never>?

    override init() { super.init(); synth.delegate = self }

    func toggle() { if listening || starting { stop() } else { Task { await start() } } }

    /// Takes down everything said until `release`, telling of it as it goes.
    func dictate(_ words: @escaping (String) -> Void) async {
        if listening || starting { stop() }
        writes = words
        forChat = true
        await start(pushToTalk: true)
        if !listening { forChat = false; writes = nil }
    }

    func start(pushToTalk: Bool = false) async {
        guard !listening, !starting else { return }
        session &+= 1
        let mine = session
        held = pushToTalk
        heldWords = ""
        releasePending = false
        starting = true
        defer { if session == mine { starting = false } }
        problem = nil
        await warm()
        guard session == mine else { return }
        let allowed = await AVCaptureDevice.requestAccess(for: .audio)
        guard session == mine else { return }
        guard allowed else { deny("Microphone", "Privacy_Microphone"); return }
        if modern == nil {
            let speech = await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) } }
            guard session == mine else { return }
            guard speech == .authorized else { deny("Speech Recognition", "Privacy_SpeechRecognition"); return }
            guard let recognizer, recognizer.isAvailable else { problem = "Speech recognition is not available for your language."; return }
            guard recognizer.supportsOnDeviceRecognition else {
                problem = "On-device speech is not installed for your language. Turn on Dictation in System Settings › Keyboard."
                return
            }
        }
        do { try open() } catch { problem = error.localizedDescription; return }
        listening = true
        listen()
        listenForSilence()
        if releasePending { release() }
    }

    /// Holding the key silences the Mac for a moment. Listening all the time leaves the sound on and cancels it out instead.
    private func open() throws {
        if held { Speakers.silence() }
        guard !held, Speakers.audible else { try microphone.start(); return }
        do { try microphone.start(cancelling: true) } catch { try microphone.start() }
        opened = Date()
    }

    private func deny(_ what: String, _ pane: String) {
        problem = "\(what) is switched off for Tandem. Turn it on in the window that just opened, then press the mic again."
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
    }

    /// A muted or wrong microphone looks exactly like nobody speaking, so say which one is being used.
    private func listenForSilence() {
        loudest = 0
        check?.cancel()
        check = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, listening, loudest < 0.002 else { return }
            problem = "No sound is coming from \(Microphone.name). Check System Settings › Sound › Input."
        }
    }

    private func arrived(_ buffer: AVAudioPCMBuffer, _ loud: Float) {
        guard listening else { return }
        onAudio?(buffer)
        level = loud
        loudest = max(loudest, loud)
        // Steady noise such as music becomes the room after a few seconds. A voice comes and goes.
        room = loud < room ? room + (loud - room) * 0.1 : min(room * 1.004 + 0.00002, 0.5)
        if loud > max(0.03, room * 2.2) { lastVoice = Date() }
        if problem != nil, loud > 0.02 { problem = nil }
    }

    private func deviceChanged() {
        // Switching echo cancelling on reports itself as a change of device.
        guard listening, Date().timeIntervalSince(opened) > 1.5 else { return }
        do { try open(); listen(); listenForSilence() } catch { stop(); problem = error.localizedDescription }
    }

    /// Finds the better recognizer before it is needed.
    func warm() async {
        guard !prepared else { return }
        prepared = true
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            modern = await ModernEar.prepare()
            // Still arriving: look again next time.
            if modern == nil { prepared = false }
        }
        #endif
    }

    private func listen() {
        pause?.cancel()
        round += 1
        let mine = round
        ear?.cancel()
        partial = heldWords
        let text: (String) -> Void = { [weak self] text in
            guard let self, self.round == mine, self.listening else { return }
            let words = self.heldWords.isEmpty ? text : self.heldWords + " " + text
            if words != self.partial { self.heard(words) }
        }
        // Recognition ends by itself after long silences; begin again.
        let end: () -> Void = { [weak self] in
            Task {
                try? await Task.sleep(for: .milliseconds(150))
                guard let self, self.round == mine, self.listening, !self.releasePending else { return }
                if self.held { self.heldWords = self.partial; self.listen() } else { self.flush() }
            }
        }
        var next: (any Ear)?
        #if compiler(>=6.2)
        if #available(macOS 26, *), let setup = modern as? ModernEar.Setup {
            next = ModernEar(setup, names: Self.phrases, more: names, onText: text, onEnd: end)
        }
        #endif
        if next == nil, let recognizer { next = ClassicEar(recognizer, names: Self.phrases, onText: text, onEnd: end) }
        ear = next
        feed.use(next?.hear)
    }

    private static let phrases = ["Tandem", "Photo Booth", "rock paper scissors", "show grid", "click grid", "grid back", "show numbers",
                                  "select text", "watch for text", "close this tab", "sketch me a",
                                  "bar chart", "pie chart", "line chart", "sketch a chart", "make a chart", "timeline", "mind map", "diagram"]

    private func heard(_ text: String) {
        partial = text
        pause?.cancel()
        if forChat { if !releasePending { writes?(text) }; return }
        let normalized = text.lowercased().trimmingCharacters(in: .punctuationCharacters)
        if ["actually", "wait", "hold on", "no", "pause", "instead", "stop"].contains(normalized) ||
           ["actually ", "wait ", "no, ", "instead "].contains(where: { normalized.hasPrefix($0) }) {
            onCorrection?()
        }
        guard !releasePending else { return }
        let plan = Instant.plan(text) { Apps.find($0) != nil }, action = plan?.first
        let urgent = action == .stop || ["pause", "hold on", "pause task"].contains(normalized)
        guard !held || urgent else { return }
        // Dictation and replacements need a full pause. A partial phrase must never be committed as an edit.
        let wait: Int
        switch action {
        case .showNumbers, .openApp, .grid: wait = 320
        // “Close this” may be the start of “close this tab and the next one”, and closing is hard to take back.
        case .quitApp: wait = 550
        case .clickLabel, .markLabel: wait = 400
        case .run(let commands):
            wait = commands.allSatisfy { command in
                switch command { case .scroll, .clear, .media: return true; default: return false }
            } ? 180 : commands.allSatisfy { if case .key = $0 { return true } else { return false } } ? 550 : 700
        // People stop to think in the middle of a sentence. Half of one is worse than a slightly later whole one.
        default: wait = Instant.unfinished(normalized) ? 1700 : 850
        }
        pause = Task {
            try? await Task.sleep(for: .milliseconds(urgent ? 80 : wait))
            // Still talking, though the words have not come through yet.
            let quiet = urgent ? 0 : min(max(Double(wait) / 1000, 0.35), 0.7)
            for _ in 0..<80 where !Task.isCancelled && Date().timeIntervalSince(lastVoice) < quiet { try? await Task.sleep(for: .milliseconds(40)) }
            guard !Task.isCancelled, listening else { return }
            // A command that is already understood goes now. Anything else gets the recognizer's second thoughts.
            if plan != nil { send(Heard(text: text)); if listening { listen() } } else { flush() }
        }
    }

    private func send(_ heard: Heard) {
        pause?.cancel()
        heldWords = ""
        partial = ""
        if !heard.text.isEmpty { onUtterance?(heard) }
    }

    func keepListening() {
        held = false
        Speakers.restore()
        if listening { try? open() }
        if !partial.isEmpty { heard(partial) }
    }

    /// Sends what has been heard so far. A fresh ear takes over first, so nothing said meanwhile is lost.
    private func flush() {
        let done = ear, before = heldWords, rough = partial, mine = session
        ear = nil
        heldWords = ""
        if listening { listen() }
        Task {
            var h = await done?.finish() ?? Heard()
            if h.text.isEmpty { h.text = rough } else if !before.isEmpty { h.text = before + " " + h.text }
            guard session == mine, !h.text.isEmpty else { return }
            onUtterance?(h)
        }
    }

    /// Letting go of the talk key: hear the last word out, send it, and stop listening.
    func release() {
        releasePending = true
        pause?.cancel()
        guard listening else { return }
        let mine = session
        releaseTask?.cancel()
        releaseTask = Task {
            // The last word is often still on its way.
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled, session == mine, listening else { return }
            feed.use(nil)
            let done = ear, before = heldWords
            ear = nil
            var h = await done?.finish() ?? Heard()
            guard !Task.isCancelled, session == mine, listening else { return }
            if h.text.isEmpty { h.text = partial } else if !before.isEmpty { h.text = before + " " + h.text }
            let writes = forChat ? writes : nil
            stop()
            if !h.text.isEmpty { if let writes { writes(h.text) } else { onUtterance?(h) } }
        }
    }

    func stop() {
        Speakers.restore()
        session &+= 1
        starting = false
        releaseTask?.cancel()
        releasePending = false
        held = false
        heldWords = ""
        defer { forChat = false; writes = nil }
        guard listening else { return }
        listening = false
        round += 1
        pause?.cancel()
        check?.cancel()
        microphone.stop()
        feed.use(nil)
        ear?.cancel()
        ear = nil
        partial = ""
        level = 0
    }

    /// Development only: plays a recording through everything a live voice goes through, at the speed it was spoken.
    func rehearse(_ url: URL) async {
        await warm()
        guard let file = try? AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false) else { return }
        session &+= 1
        listening = true
        listen()
        while let b = AVAudioPCMBuffer(pcmFormat: Microphone.format, frameCapacity: 512), (try? file.read(into: b, frameCount: 512)) != nil, b.frameLength > 0 {
            var power: Float = 0
            for i in 0..<Int(b.frameLength) { let v = b.floatChannelData![0][i]; power += v * v }
            feed.append(b)
            arrived(b, min(1, (power / Float(b.frameLength)).squareRoot() * 12))
            try? await Task.sleep(for: .milliseconds(32))
        }
        try? await Task.sleep(for: .seconds(2))
        stop()
    }

    /// Development only, for pictures.
    func preview(_ on: Bool, _ loud: Float) { listening = on; level = loud }

    // MARK: Speaking

    func say(_ text: String) {
        synth.stopSpeaking(at: .immediate)
        feed.mute(true)
        synth.speak(AVSpeechUtterance(string: text))
    }

    func hush() { synth.stopSpeaking(at: .immediate); feed.mute(false) }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
        // Let the room go quiet before listening again.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { MainActor.assumeIsolated { if !self.synth.isSpeaking { self.feed.mute(false) } } }
    }
}
