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

    override init() { super.init(); synth.delegate = self }

    func toggle() { if listening { stop() } else { Task { await start() } } }

    func start() async {
        guard !listening, !starting else { return }
        starting = true
        defer { starting = false }
        problem = nil
        let speech = await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) } }
        guard await AVCaptureDevice.requestAccess(for: .audio) else { deny("Microphone", "Privacy_Microphone"); return }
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
        round += 1
        let mine = round
        task?.cancel()
        partial = ""
        let r = SFSpeechAudioBufferRecognitionRequest()
        r.requiresOnDeviceRecognition = true
        r.shouldReportPartialResults = true
        r.contextualStrings = ["Photo Booth", "rock paper scissors", "circle", "highlight", "Tandem"]
        feed.use(r)
        task = recognizer?.recognitionTask(with: r) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString, failed = error != nil
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.round == mine, self.listening else { return }
                    if let text, !text.isEmpty, text != self.partial { self.heard(text) }
                    // Recognition ends by itself after long silences; begin again.
                    if failed {
                        Task { try? await Task.sleep(for: .milliseconds(150)); if self.round == mine, self.listening { self.flush(); self.listen() } }
                    }
                }
            }
        }
    }

    private func heard(_ text: String) {
        partial = text
        pause?.cancel()
        let quick = Instant.parse(text) != nil
        pause = Task {
            try? await Task.sleep(for: .milliseconds(quick ? 350 : 750))
            guard !Task.isCancelled, listening else { return }
            flush()
            listen()
        }
    }

    /// Sends what has been heard so far, so nothing is lost when recognition restarts.
    private func flush() {
        pause?.cancel()
        let text = partial
        partial = ""
        if !text.isEmpty { onUtterance?(text) }
    }

    /// Letting go of the talk key: hear the last word out, send it, and stop listening.
    func release() {
        guard listening else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(350))
            let text = partial
            stop()
            if !text.isEmpty { onUtterance?(text) }
        }
    }

    func stop() {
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
