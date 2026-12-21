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
    var onUtterance: ((String) -> Void)?
    var onCorrection: (() -> Void)?
    /// Development only: sees exactly what the recognizer is given.
    var onAudio: ((AVAudioPCMBuffer) -> Void)?

    /// The audio thread writes here while the main thread swaps requests.
    private final class Feed: @unchecked Sendable {
        private let lock = NSLock()
        private var request: SFSpeechAudioBufferRecognitionRequest?
        private var muted = false
        func use(_ r: SFSpeechAudioBufferRecognitionRequest?) { lock.withLock { request = r } }
        /// Tandem's own voice would otherwise come back in through the microphone.
        func mute(_ on: Bool) { lock.withLock { muted = on } }
        func end() { lock.withLock { request?.endAudio() } }
        func append(_ b: AVAudioPCMBuffer) { lock.withLock { if !muted { request?.append(b) } } }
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
    private var task: SFSpeechRecognitionTask?
    private var pause: Task<Void, Never>?
    private var check: Task<Void, Never>?
    private var round = 0
    private var loudest: Float = 0
    private var starting = false
    private var session = 0
    private var held = false
    private var heldWords = ""
    private var releasePending = false
    /// The recognizer has nothing more to add to what was said.
    private var complete = false
    private var releaseTask: Task<Void, Never>?

    override init() { super.init(); synth.delegate = self }

    func toggle() { if listening || starting { stop() } else { Task { await start() } } }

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
        let speech = await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) } }
        guard session == mine else { return }
        let allowed = await AVCaptureDevice.requestAccess(for: .audio)
        guard session == mine else { return }
        guard allowed else { deny("Microphone", "Privacy_Microphone"); return }
        guard speech == .authorized else { deny("Speech Recognition", "Privacy_SpeechRecognition"); return }
        guard let recognizer, recognizer.isAvailable else { problem = "Speech recognition is not available for your language."; return }
        guard recognizer.supportsOnDeviceRecognition else {
            problem = "On-device speech is not installed for your language. Turn on Dictation in System Settings › Keyboard."
            return
        }
        do { try microphone.start() } catch { problem = error.localizedDescription; return }
        listening = true
        listen()
        listenForSilence()
        if releasePending { release() }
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
        if problem != nil, loud > 0.02 { problem = nil }
    }

    private func deviceChanged() {
        guard listening else { return }
        do { try microphone.start(); listen(); listenForSilence() } catch { stop(); problem = error.localizedDescription }
    }

    private func listen() {
        pause?.cancel()
        round += 1
        complete = false
        let mine = round
        task?.cancel()
        partial = heldWords
        let r = SFSpeechAudioBufferRecognitionRequest()
        r.requiresOnDeviceRecognition = true
        r.shouldReportPartialResults = true
        r.contextualStrings = ["Photo Booth", "rock paper scissors", "circle", "highlight", "Tandem",
                               "show grid", "click grid", "grid back", "show numbers", "select text", "watch for text"]
        feed.use(r)
        task = recognizer?.recognitionTask(with: r) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString, ended = error != nil || result?.isFinal == true
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.round == mine, self.listening else { return }
                    if let text, !text.isEmpty {
                        let words = self.heldWords.isEmpty ? text : self.heldWords + " " + text
                        if words != self.partial { self.heard(words) }
                    }
                    if ended { self.complete = true }
                    // Recognition ends by itself after long silences; begin again.
                    if ended && !self.releasePending {
                        Task {
                            try? await Task.sleep(for: .milliseconds(150))
                            guard self.round == mine, self.listening, !self.releasePending else { return }
                            if self.held { self.heldWords = self.partial } else { self.flush() }
                            if self.listening { self.listen() }
                        }
                    }
                }
            }
        }
    }

    private func heard(_ text: String) {
        partial = text
        pause?.cancel()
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
        case .showNumbers, .openApp, .quitApp, .grid: wait = 260
        case .clickLabel, .markLabel: wait = 300
        case .run(let commands):
            wait = commands.allSatisfy { command in
                switch command { case .scroll, .clear, .media: return true; default: return false }
            } ? 180 : commands.allSatisfy { if case .key = $0 { return true } else { return false } } ? 260 : 650
        default: wait = Instant.unfinished(normalized) ? 1000 : 480
        }
        pause = Task {
            try? await Task.sleep(for: .milliseconds(urgent ? 80 : wait))
            guard !Task.isCancelled, listening else { return }
            flush()
            if listening { listen() }
        }
    }

    func keepListening() {
        held = false
        if !partial.isEmpty { heard(partial) }
    }

    /// Sends what has been heard so far, so nothing is lost when recognition restarts.
    private func flush() {
        pause?.cancel()
        let text = partial
        heldWords = ""
        partial = ""
        if !text.isEmpty { onUtterance?(text) }
    }

    /// Letting go of the talk key: hear the last word out, send it, and stop listening.
    func release() {
        releasePending = true
        pause?.cancel()
        guard listening else { return }
        let mine = session
        releaseTask?.cancel()
        releaseTask = Task {
            // The last word is often still on its way. Leave as soon as the recognizer says that was all.
            try? await Task.sleep(for: .milliseconds(60))
            feed.end()
            for _ in 0..<29 where !complete && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(10)) }
            guard !Task.isCancelled, session == mine, listening else { return }
            let text = partial
            stop()
            if !text.isEmpty { onUtterance?(text) }
        }
    }

    func stop() {
        session &+= 1
        starting = false
        releaseTask?.cancel()
        releasePending = false
        held = false
        heldWords = ""
        guard listening else { return }
        listening = false
        round += 1
        pause?.cancel()
        check?.cancel()
        microphone.stop()
        feed.use(nil)
        task?.cancel()
        partial = ""
        level = 0
    }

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
