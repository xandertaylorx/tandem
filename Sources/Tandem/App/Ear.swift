import AVFoundation
import Speech

/// What was said, and what else it might have been. A second opinion often has the name the first one missed.
struct Heard: Equatable {
    var text = ""
    var others: [String] = []
}

/// Listens to one utterance.
@MainActor
protocol Ear: AnyObject {
    /// Called on the audio thread.
    var hear: @Sendable (AVAudioPCMBuffer) -> Void { get }
    /// Waits for the last words, then gives the best version of all of it.
    func finish() async -> Heard
    func cancel()
}

/// Apple's older recognizer, for Macs without the new one.
@MainActor
final class ClassicEar: Ear {
    let hear: @Sendable (AVAudioPCMBuffer) -> Void
    private let request = SFSpeechAudioBufferRecognitionRequest()
    private var task: SFSpeechRecognitionTask?
    private var text = "", ended = false

    init(_ recognizer: SFSpeechRecognizer, names: [String], onText: @escaping (String) -> Void, onEnd: @escaping () -> Void) {
        nonisolated(unsafe) let r = request
        hear = { r.append($0) }
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.contextualStrings = Array(names.prefix(100))
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let words = result?.bestTranscription.formattedString, over = error != nil || result?.isFinal == true
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, !self.ended else { return }
                    if let words, !words.isEmpty { self.text = words; onText(words) }
                    if over { self.ended = true; onEnd() }
                }
            }
        }
    }

    func finish() async -> Heard {
        request.endAudio()
        for _ in 0..<30 where !ended { try? await Task.sleep(for: .milliseconds(10)) }
        cancel()
        return Heard(text: text)
    }

    func cancel() { ended = true; task?.cancel() }
}

#if compiler(>=6.2)
/// The recognizer that came with macOS 26. It is far better with whole sentences. The dictation one runs beside it,
/// because that one can be told the names on the screen.
@available(macOS 26, *)
@MainActor
final class ModernEar: Ear {
    struct Setup: Sendable { let locale: Locale; let second: Locale?; let format: AVAudioFormat }

    let hear: @Sendable (AVAudioPCMBuffer) -> Void
    private let input: AsyncStream<AnalyzerInput>.Continuation
    private let analyzer: SpeechAnalyzer
    private var work: [Task<Void, Never>] = []
    private var started: Task<Void, Error>?
    private var first = Pieces(), second = Pieces()
    private var over = false

    /// A guess replaces earlier guesses about the same moment. A final result replaces every guess.
    private struct Pieces {
        private var all: [(start: Double, text: String, final: Bool)] = []
        mutating func take(_ text: String, from start: Double, final: Bool) {
            all.removeAll { !$0.final && (final || $0.start >= start - 0.3) }
            all.append((start, text, final))
        }
        var text: String { all.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    /// Nil when this Mac or language has no model yet. macOS then fetches it in the background, ready for next time.
    static func prepare() async -> Setup? {
        guard SpeechTranscriber.isAvailable, let locale = await SpeechTranscriber.supportedLocale(equivalentTo: .current) else { return nil }
        let probe = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
        guard await AssetInventory.status(forModules: [probe]) == .installed else {
            Task { try? await AssetInventory.assetInstallationRequest(supporting: [probe])?.downloadAndInstall() }
            return nil
        }
        var second = await DictationTranscriber.supportedLocale(equivalentTo: .current), modules: [any SpeechModule] = [probe]
        if let l = second {
            let other = DictationTranscriber(locale: l, preset: .progressiveShortDictation)
            if await AssetInventory.status(forModules: [other]) == .installed { modules.append(other) } else { second = nil }
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: modules, considering: Microphone.format) else { return nil }
        return Setup(locale: locale, second: second, format: format)
    }

    init(_ setup: Setup, names: [String], more: @escaping @MainActor () async -> [String], onText: @escaping (String) -> Void, onEnd: @escaping () -> Void) {
        let (stream, input) = AsyncStream<AnalyzerInput>.makeStream()
        self.input = input
        nonisolated(unsafe) let convert = AVAudioConverter(from: Microphone.format, to: setup.format), format = setup.format
        hear = { buffer in
            let room = AVAudioFrameCount(Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate) + 32
            guard let convert, let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: room) else { return }
            nonisolated(unsafe) var given = false
            nonisolated(unsafe) let source = buffer
            convert.convert(to: out, error: nil) { _, status in
                if given { status.pointee = .noDataNow; return nil }
                given = true
                status.pointee = .haveData
                return source
            }
            if out.frameLength > 0 { input.yield(AnalyzerInput(buffer: out)) }
        }
        let main = SpeechTranscriber(locale: setup.locale, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults], attributeOptions: [])
        let other = setup.second.map { DictationTranscriber(locale: $0, preset: .progressiveShortDictation) }
        var modules: [any SpeechModule] = [main]
        if let other { modules.append(other) }
        let analyzer = SpeechAnalyzer(modules: modules, options: .init(priority: .userInitiated, modelRetention: .lingering))
        self.analyzer = analyzer
        // Sound that arrives before this is ready waits in the stream, so the first word is never lost.
        started = Task {
            func know(_ names: [String]) async {
                let context = AnalysisContext()
                context.contextualStrings[.general] = names
                try? await analyzer.setContext(context)
            }
            await know(names)
            try await analyzer.start(inputSequence: stream)
            await know(await more() + names)
        }
        work.append(Task { [weak self] in
            do {
                for try await r in main.results {
                    guard let self else { return }
                    self.first.take(String(r.text.characters), from: r.range.start.seconds, final: r.isFinal)
                    let all = self.first.text
                    if !all.isEmpty, !self.over { onText(all) }
                }
            } catch {}
            if let self, !self.over { onEnd() }
        })
        if let other {
            work.append(Task { [weak self] in
                do {
                    for try await r in other.results {
                        guard let self else { return }
                        self.second.take(String(r.text.characters), from: r.range.start.seconds, final: r.isFinal)
                    }
                } catch {}
            })
        }
    }

    func finish() async -> Heard {
        over = true
        input.finish()
        let ending = Task {
            try? await started?.value
            try? await analyzer.finalizeAndFinishThroughEndOfInput()
            for w in work { await w.value }
        }
        // Usually done in a tenth of a second. What was heard so far is good enough if not.
        let limit = Task { try? await Task.sleep(for: .milliseconds(900)); if !Task.isCancelled { cancel() } }
        await ending.value
        limit.cancel()
        let best = first.text, also = second.text
        func bare(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
        if best.isEmpty { return Heard(text: also) }
        return Heard(text: best, others: also.isEmpty || bare(also) == bare(best) ? [] : [also])
    }

    func cancel() {
        over = true
        input.finish()
        work.forEach { $0.cancel() }
        let a = analyzer
        Task { await a.cancelAndFinishNow() }
    }
}
#endif
