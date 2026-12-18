import CoreGraphics
import CoreVideo
import TandemCore
import Vision

/// On-device text recognition, for apps that expose little through Accessibility. The fast mode
/// reads interface text well in about 60 ms; the accurate mode can take a minute to load the first time.
enum TextReader {
    private static let queue = DispatchQueue(label: "tandem.text", qos: .userInteractive)

    /// Loads the recognizer ahead of the first request.
    static func warm() {
        queue.async {
            var pixels: CVPixelBuffer?
            CVPixelBufferCreate(nil, 64, 32, kCVPixelFormatType_32BGRA, nil, &pixels)
            if let pixels { try? VNImageRequestHandler(cvPixelBuffer: pixels).perform([request()]) }
        }
    }

    private static func request() -> VNRecognizeTextRequest {
        let r = VNRecognizeTextRequest()
        r.recognitionLevel = .fast
        r.usesLanguageCorrection = false
        return r
    }

    /// Gives up after `limit` seconds rather than hold up the request.
    static func read(_ pixels: CVPixelBuffer, display: CGRect, area: CGRect, limit: Double = 1) async -> [(text: String, frame: CGRect)] {
        let box = Once<[(text: String, frame: CGRect)]>()
        return await withCheckedContinuation { done in
            queue.async {
                let r = request()
                r.regionOfInterest = CGRect(x: (area.minX - display.minX) / display.width,
                                            y: (display.maxY - area.maxY) / display.height,
                                            width: area.width / display.width, height: area.height / display.height)
                try? VNImageRequestHandler(cvPixelBuffer: pixels).perform([r])
                let found = (r.results ?? []).compactMap { o -> (text: String, frame: CGRect)? in
                    guard let best = o.topCandidates(1).first, best.confidence > 0.3 else { return nil }
                    let b = o.boundingBox
                    return (best.string, CGRect(x: display.minX + b.minX * display.width,
                                                y: display.minY + (1 - b.maxY) * display.height,
                                                width: b.width * display.width, height: b.height * display.height))
                }
                box.finish(found, done)
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + limit) { box.finish([], done) }
        }
    }
}

/// Resumes a continuation exactly once, whichever side gets there first.
private final class Once<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func finish(_ value: T, _ c: CheckedContinuation<T, Never>) {
        guard lock.withLock({ defer { done = true }; return !done }) else { return }
        c.resume(returning: value)
    }
}
