import AVFoundation
import CoreAudio

/// Captures the default microphone as one clean 16 kHz channel, whatever the hardware offers.
/// Apple's echo-cancelling mode hands back up to nine channels on Macs, and speech recognition accepts them all and
/// then silently ignores them. Only the first, which is the cleaned one, is ever passed on.
final class Microphone: @unchecked Sendable {
    static let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!

    private var engine: AVAudioEngine?
    private var token: NSObjectProtocol?
    private var envelope: Float = 0.02
    /// Both run on the audio thread.
    private let onAudio: @Sendable (AVAudioPCMBuffer, Float) -> Void
    private let onChange: @Sendable () -> Void

    init(onAudio: @escaping @Sendable (AVAudioPCMBuffer, Float) -> Void, onChange: @escaping @Sendable () -> Void) {
        self.onAudio = onAudio
        self.onChange = onChange
    }

    /// `cancelling` takes what the Mac itself is playing out of what the microphone hears.
    func start(cancelling: Bool = false) throws {
        stop()
        // A new engine each time: an old one stays tied to a microphone that may have been unplugged.
        let e = AVAudioEngine(), node = e.inputNode
        if cancelling {
            try node.setVoiceProcessingEnabled(true)
            node.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
            node.isVoiceProcessingAGCEnabled = false
        }
        let source = node.outputFormat(forBus: 0)
        guard source.sampleRate > 0, source.channelCount > 0 else { throw CaptureError.noMicrophone }
        // Only the first channel: mixing channels can cancel a voice out.
        let one = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: source.sampleRate, channels: 1, interleaved: false)!
        guard let converter = AVAudioConverter(from: one, to: Self.format) else { throw CaptureError.noMicrophone }
        node.installTap(onBus: 0, bufferSize: 1024, format: source) { [weak self] buffer, _ in
            self?.take(buffer, as: one, through: converter)
        }
        token = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: e, queue: nil) { [onChange] _ in onChange() }
        e.prepare()
        do { try e.start() } catch { node.removeTap(onBus: 0); throw error }
        engine = e
    }

    private func take(_ b: AVAudioPCMBuffer, as one: AVAudioFormat, through converter: AVAudioConverter) {
        guard let d = b.floatChannelData, b.frameLength > 0,
              let mono = AVAudioPCMBuffer(pcmFormat: one, frameCapacity: b.frameLength) else { return }
        mono.frameLength = b.frameLength
        let out = mono.floatChannelData![0], n = Int(b.frameLength), step = b.stride
        var peak: Float = 0, power: Float = 0
        for i in 0..<n { let v = d[0][i * step]; out[i] = v; peak = max(peak, abs(v)); power += v * v }
        // Lift a quiet voice to a normal level, quickly down and slowly up, without amplifying an empty room much.
        envelope = max(peak, envelope * 0.995, 0.02)
        let gain = min(8, max(1, 0.35 / envelope))
        for i in 0..<n { out[i] = max(-1, min(1, out[i] * gain)) }
        let room = AVAudioFrameCount(Double(n) * Self.format.sampleRate / one.sampleRate) + 32
        guard let ready = AVAudioPCMBuffer(pcmFormat: Self.format, frameCapacity: room) else { return }
        var given = false
        converter.convert(to: ready, error: nil) { _, status in
            if given { status.pointee = .noDataNow; return nil }
            given = true
            status.pointee = .haveData
            return mono
        }
        if ready.frameLength > 0 { onAudio(ready, min(1, (power / Float(n)).squareRoot() * 12)) }
    }

    func stop() {
        if let token { NotificationCenter.default.removeObserver(token) }
        token = nil
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
    }

    enum CaptureError: LocalizedError {
        case noMicrophone
        var errorDescription: String? { "No microphone was found. Choose one in System Settings › Sound › Input." }
    }

    /// The name of the microphone macOS is set to use, for telling the user which one is silent.
    static var name: String { AVCaptureDevice.default(for: .audio)?.localizedName ?? "your microphone" }
}
