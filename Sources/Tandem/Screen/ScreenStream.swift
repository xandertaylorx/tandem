import AppKit
import CoreImage
import ScreenCaptureKit
import TandemCore

/// A live feed of one display. macOS only delivers a frame when something changed, so the
/// feed doubles as the signal for "the screen has settled" and "something just happened".
final class ScreenStream: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "tandem.screen", qos: .userInteractive)
    private let context = CIContext(options: [.cacheIntermediates: false])
    private var stream: SCStream?
    private var latest: CVPixelBuffer?
    private var changedAt = CFAbsoluteTimeGetCurrent()
    private var changes = 0
    private(set) var displayID: CGDirectDisplayID = 0
    var excluded: Set<String> = []

    static var allowed: Bool { CGPreflightScreenCaptureAccess() }

    func start(display id: CGDirectDisplayID) async throws {
        if stream != nil, id == displayID { return }
        await stop()
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let display = content.displays.first(where: { $0.displayID == id }) ?? content.displays.first else {
            throw ProviderError("No display to look at.")
        }
        let config = SCStreamConfiguration()
        let scale = min(1, 1920 / CGFloat(display.width))
        config.width = Int(CGFloat(display.width) * scale)
        config.height = Int(CGFloat(display.height) * scale)
        config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        config.showsCursor = false
        config.queueDepth = 3
        let s = SCStream(filter: filter(content, display), configuration: config, delegate: self)
        try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try await s.startCapture()
        stream = s
        displayID = display.displayID
        // The first frame arrives right after capture starts.
        for _ in 0..<40 where frame() == nil { try? await Task.sleep(for: .milliseconds(10)) }
    }

    /// Tandem's own windows and private apps are left out of the feed entirely.
    private func filter(_ content: SCShareableContent, _ display: SCDisplay) -> SCContentFilter {
        let mine = ProcessInfo.processInfo.processIdentifier
        let hidden = content.applications.filter { excluded.contains($0.bundleIdentifier) || $0.processID == mine }
        return SCContentFilter(display: display, excludingApplications: hidden, exceptingWindows: [])
    }

    /// Call when an app launches, so a private app opened mid-session is hidden too.
    func refreshExclusions() async {
        guard let s = stream,
              let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false),
              let display = content.displays.first(where: { $0.displayID == displayID }) else { return }
        try? await s.updateContentFilter(filter(content, display))
    }

    func stop() async {
        let s = stream
        stream = nil
        lock.withLock { latest = nil }
        try? await s?.stopCapture()
    }

    var running: Bool { stream != nil }

    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, let pixels = buffer.imageBuffer,
              let info = (CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false)
                  as? [[SCStreamFrameInfo: Any]])?.first,
              let raw = info[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete else { return }
        // A blinking caret or ticking clock repaints a sliver; that is not the screen changing.
        let dirty = (info[.dirtyRects] as? [CFDictionary] ?? []).compactMap { CGRect(dictionaryRepresentation: $0) }
            .reduce(0) { $0 + $1.width * $1.height }
        let total = CGFloat(CVPixelBufferGetWidth(pixels) * CVPixelBufferGetHeight(pixels))
        lock.withLock {
            latest = pixels
            if dirty == 0 || dirty / total > 0.0008 { changedAt = CFAbsoluteTimeGetCurrent(); changes += 1 }
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        self.stream = nil
        lock.withLock { latest = nil }
    }

    func frame() -> CVPixelBuffer? { lock.withLock { latest } }
    var changeCount: Int { lock.withLock { changes } }
    private var quietFor: Double { lock.withLock { CFAbsoluteTimeGetCurrent() - changedAt } }

    /// Returns as soon as the screen has been still for `quiet` seconds, or after `limit`.
    func settle(quiet: Double = 0.07, limit: Double = 0.8) async {
        guard running else { try? await Task.sleep(for: .milliseconds(150)); return }
        let start = CFAbsoluteTimeGetCurrent()
        // Give the app one beat to start reacting before judging it still.
        try? await Task.sleep(for: .milliseconds(35))
        while CFAbsoluteTimeGetCurrent() - start < limit, quietFor < quiet {
            if Task.isCancelled { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    /// Waits for a visible change. Returns false on timeout.
    func waitForChange(limit: Double) async -> Bool {
        let before = changeCount, start = CFAbsoluteTimeGetCurrent()
        while CFAbsoluteTimeGetCurrent() - start < limit {
            if Task.isCancelled { return false }
            if changeCount != before { return true }
            try? await Task.sleep(for: .milliseconds(30))
        }
        return false
    }

    /// JPEG of the latest frame, scaled to the coordinate space the model uses.
    func jpeg(size: CGSize) -> Data? {
        guard let pixels = frame() else { return nil }
        let image = CIImage(cvPixelBuffer: pixels)
        let scaled = image.transformed(by: CGAffineTransform(scaleX: size.width / image.extent.width,
                                                             y: size.height / image.extent.height))
        let options = [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.6]
        return context.jpegRepresentation(of: scaled, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, options: options)
    }
}
