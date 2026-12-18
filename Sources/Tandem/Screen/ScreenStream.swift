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
    private var active: SCStream?
    private var stream: SCStream? { lock.withLock { active } }
    private var latest: CVPixelBuffer?
    private var changedAt = CFAbsoluteTimeGetCurrent()
    private var changes = 0
    private var display: CGDirectDisplayID = 0
    var displayID: CGDirectDisplayID { lock.withLock { display } }
    private var blocked: Set<String> = []
    var excluded: Set<String> {
        get { lock.withLock { blocked } }
        set { lock.withLock { blocked = newValue; invalidateLocked(); latest = nil } }
    }
    private var recent: [(time: CFAbsoluteTime, jpeg: Data)] = []
    private var past: [(time: CFAbsoluteTime, gray: GrayFrame)] = []
    private var _recording = false
    private var _area: CGRect?
    private var redactions: [CGRect] = []
    private var generation = 0

    /// In-flight encodes must never repopulate a cleared history.
    private func invalidateLocked() {
        generation &+= 1
        recent = []
        past = []
    }

    func scope(to area: CGRect?, hiding fields: [CGRect] = []) {
        lock.withLock {
            if _area != area || redactions != fields {
                invalidateLocked()
                _area = area
                redactions = fields
            }
        }
    }

    /// While on, keeps small frames of the last few seconds, so the model can see what just happened.
    var recording: Bool {
        get { lock.withLock { _recording } }
        set { lock.withLock { _recording = newValue; if !newValue { invalidateLocked() } } }
    }

    static var allowed: Bool { CGPreflightScreenCaptureAccess() }

    func start(display id: CGDirectDisplayID) async throws {
        if stream != nil, id == displayID { return }
        await stop()
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let display = content.displays.first(where: { $0.displayID == id }) else {
            throw ProviderError("No display to look at.")
        }
        let config = SCStreamConfiguration()
        let scale = min(1, 1920 / CGFloat(display.width))
        config.width = Int(CGFloat(display.width) * scale)
        config.height = Int(CGFloat(display.height) * scale)
        config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        config.showsCursor = false
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.queueDepth = 3
        let s = SCStream(filter: filter(content, display), configuration: config, delegate: self)
        try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        lock.withLock { active = s; self.display = display.displayID }
        do { try await s.startCapture() } catch {
            discard(s)
            throw error
        }
        // The first frame arrives right after capture starts.
        for _ in 0..<40 where frame() == nil { try? await Task.sleep(for: .milliseconds(10)) }
    }

    /// Tandem's own windows and private apps are left out of the feed entirely.
    private func filter(_ content: SCShareableContent, _ display: SCDisplay) -> SCContentFilter {
        let mine = ProcessInfo.processInfo.processIdentifier
        let hidden = content.applications.filter { excluded.contains($0.bundleIdentifier) || $0.processID == mine }
        return SCContentFilter(display: display, excludingApplications: hidden, exceptingWindows: [])
    }

    func stop() async {
        guard let s = stream else { return }
        discard(s)
        try? await s.stopCapture()
    }

    private func discard(_ s: SCStream) {
        lock.withLock {
            guard active === s else { return }
            active = nil
            latest = nil
            _area = nil
            redactions = []
            invalidateLocked()
        }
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
        let ticket: Int? = lock.withLock {
            guard active === stream else { return nil }
            latest = pixels
            if dirty == 0 || dirty / total > 0.0008 { changedAt = CFAbsoluteTimeGetCurrent(); changes += 1 }
            return _recording && _area != nil ? generation : nil
        }
        guard let ticket else { return }
        let now = CFAbsoluteTimeGetCurrent()
        if lock.withLock({ _recording && now - (past.last?.time ?? 0) > 0.06 }), let g = gray() {
            lock.withLock {
                guard ticket == generation else { return }
                past.append((now, g))
                past.removeAll { now - $0.time > 5 }
            }
        }
        guard lock.withLock({ _recording && now - (recent.last?.time ?? 0) > 0.12 }) else { return }
        let bounds = CGDisplayBounds(displayID), size = Observer.modelSize(bounds)
        guard let small = jpeg(size: CGSize(width: size.width / 2, height: size.height / 2), quality: 0.5) else { return }
        lock.withLock {
            guard ticket == generation else { return }
            recent.append((now, small))
            recent.removeAll { now - $0.time > 8 }
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        discard(stream)
    }

    /// A quarter-size grey copy, for following things that drawings are attached to.
    func gray() -> GrayFrame? {
        guard let p = frame(), CVPixelBufferGetPixelFormatType(p) == kCVPixelFormatType_32BGRA else { return nil }
        CVPixelBufferLockBaseAddress(p, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(p, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(p)?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let row = CVPixelBufferGetBytesPerRow(p), w = CVPixelBufferGetWidth(p) / 4, h = CVPixelBufferGetHeight(p) / 4
        let pixels = [UInt8](unsafeUninitializedCapacity: w * h) { out, n in
            for y in 0..<h {
                // Averaging a 2x2 grid in each block is enough to keep text from shimmering.
                let a = base + (y * 4 + 1) * row, b = base + (y * 4 + 3) * row
                for x in 0..<w {
                    let i = x * 16 + 4, j = i + 8
                    let green = Int(a[i + 1]) + Int(a[j + 1]) + Int(b[i + 1]) + Int(b[j + 1])
                    let red = Int(a[i + 2]) + Int(b[j + 2]), blue = Int(a[j]) + Int(b[i])
                    out[y * w + x] = UInt8((green + red + blue) / 8)
                }
            }
            n = w * h
        }
        return GrayFrame(width: w, height: h, pixels: pixels)
    }

    /// The model answers about a picture that is already a second old. This finds what was in `rect` then
    /// and follows it up to now, so drawings and clicks land on moving things.
    func follow(_ rect: CGRect, since time: CFAbsoluteTime) async -> (tracker: Tracker, rect: CGRect)? {
        let bounds = CGDisplayBounds(displayID)
        return await Task.detached(priority: .userInitiated) { [self] in
            let all = lock.withLock { past }
            let first = all.lastIndex { $0.time <= time } ?? 0
            var frames = all.suffix(from: min(first, all.count)).map(\.gray)
            if let g = gray() { frames.append(g) }
            guard let start = frames.first else { return nil }
            let k = CGFloat(start.width) / bounds.width
            // The middle of the box, so the pattern is the thing itself and not what is behind it.
            let core = rect.insetBy(dx: rect.width * 0.16, dy: rect.height * 0.16)
            guard var t = Tracker(start, around: CGRect(x: (core.minX - bounds.minX) * k, y: (core.minY - bounds.minY) * k,
                                                        width: core.width * k, height: core.height * k)) else { return nil }
            for f in frames.dropFirst() { _ = t.update(f) }
            return (t, rect.offsetBy(dx: bounds.minX + t.center.x / k - rect.midX, dy: bounds.minY + t.center.y / k - rect.midY))
        }.value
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

    /// Up to `limit` small frames from since `start`, evenly spread and oldest first, without the current one.
    func frames(since start: CFAbsoluteTime, limit: Int) -> [Data] {
        let all = lock.withLock { recent }.filter { $0.time >= start }.dropLast().map(\.jpeg)
        guard all.count > limit else { return Array(all) }
        return limit < 2 ? Array(all.suffix(limit)) : (0..<limit).map { all[$0 * (all.count - 1) / (limit - 1)] }
    }

    /// JPEG of the latest frame, scaled to the coordinate space the model uses.
    func jpeg(size: CGSize, quality: Double = 0.6) -> Data? {
        let (frame, area, hidden, ticket, id) = lock.withLock { (latest, _area, redactions, generation, display) }
        let bounds = CGDisplayBounds(id)
        guard let pixels = frame, let area, bounds.width > 0, bounds.height > 0,
              !area.intersection(bounds).isEmpty else { return nil }
        let image = CIImage(cvPixelBuffer: pixels)
        var scaled = image.transformed(by: CGAffineTransform(scaleX: size.width / image.extent.width,
                                                             y: size.height / image.extent.height))
        let full = scaled.extent
        func scaledRect(_ r: CGRect) -> CGRect {
            let x = size.width / bounds.width, y = size.height / bounds.height
            return CGRect(x: (r.minX - bounds.minX) * x, y: (bounds.maxY - r.maxY) * y, width: r.width * x, height: r.height * y)
        }
        let gray = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5)).cropped(to: full)
        scaled = scaled.cropped(to: scaledRect(area.intersection(bounds))).composited(over: gray).cropped(to: full)
        for rect in hidden {
            scaled = gray.cropped(to: scaledRect(rect).integral).composited(over: scaled)
        }
        let options = [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): quality]
        let data = context.jpegRepresentation(of: scaled, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, options: options)
        return lock.withLock { ticket == generation ? data : nil }
    }
}
