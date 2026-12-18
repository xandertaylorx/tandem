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

    private let engine = AVAudioEngine()
    private let recognizer = SFSpeechRecognizer()
    private let synth = AVSpeechSynthesizer()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var pause: Task<Void, Never>?
    private var round = 0

    override init() { super.init(); synth.delegate = self }

    func toggle() { if listening { stop() } else { Task { await start() } } }

    func start() async {
        problem = nil
        let speech = await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) } }
        guard speech == .authorized, await AVCaptureDevice.requestAccess(for: .audio) else {
            problem = "Allow Microphone and Speech Recognition in System Settings › Privacy & Security."
            return
        }
        guard let recognizer, recognizer.isAvailable else { problem = "Speech recognition is not available for your language."; return }
        guard recognizer.supportsOnDeviceRecognition else {
            problem = "On-device speech is not installed for your language. Turn on Dictation in System Settings › Keyboard."
            return
        }
        guard !listening else { return }
        let node = engine.inputNode
        // Lets you speak over Tandem's own voice without it hearing itself.
        try? node.setVoiceProcessingEnabled(true)
        let format = node.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else { problem = "No microphone was found."; return }
        node.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            let loud = Self.loudness(buffer)
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.request?.append(buffer); self?.level = loud } }
        }
        do { try engine.start() } catch { node.removeTap(onBus: 0); problem = error.localizedDescription; return }
        listening = true
        listen()
    }

    private func listen() {
        round += 1
        let mine = round
        task?.cancel()
        partial = ""
        let r = SFSpeechAudioBufferRecognitionRequest()
        r.requiresOnDeviceRecognition = true
        r.shouldReportPartialResults = true
        r.taskHint = .dictation
        request = r
        task = recognizer?.recognitionTask(with: r) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.round == mine, self.listening else { return }
                    if let text, !text.isEmpty, text != self.partial { self.heard(text) }
                    // Recognition ends by itself after long silences; begin again.
                    else if error != nil {
                        Task { try? await Task.sleep(for: .milliseconds(300)); if self.round == mine, self.listening { self.listen() } }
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
            try? await Task.sleep(for: .milliseconds(quick ? 350 : 650))
            guard !Task.isCancelled, listening else { return }
            onUtterance?(text)
            listen()
        }
    }

    func stop() {
        guard listening else { return }
        listening = false
        round += 1
        pause?.cancel()
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        request?.endAudio()
        task?.cancel()
        request = nil
        partial = ""
        level = 0
    }

    private nonisolated static func loudness(_ b: AVAudioPCMBuffer) -> Float {
        guard let d = b.floatChannelData?[0], b.frameLength > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<Int(b.frameLength) { sum += d[i] * d[i] }
        return min(1, sqrt(sum / Float(b.frameLength)) * 12)
    }

    func say(_ text: String) {
        synth.stopSpeaking(at: .immediate)
        synth.speak(AVSpeechUtterance(string: text))
    }

    func hush() { synth.stopSpeaking(at: .immediate) }
}
