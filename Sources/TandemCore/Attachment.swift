import AppKit
import Foundation
import PDFKit

/// A picture or a document given along with a message. What it holds is kept in a file beside the chats.
public struct Attachment: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable { case picture, words }
    public var id = UUID()
    public var name: String
    public var kind: Kind
    public init(name: String, kind: Kind) { self.name = name; self.kind = kind }
    var file: String { id.uuidString + (kind == .picture ? ".jpg" : ".txt") }

    static let longest = 60_000

    /// Reads a file into something every model can take: a small picture, or plain words.
    public static func read(_ url: URL) throws -> (Attachment, Data) {
        let name = url.lastPathComponent, end = url.pathExtension.lowercased()
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard size < 60_000_000 else { throw ProviderError("\(name) is too big to attach.") }
        if ["png", "jpg", "jpeg", "heic", "heif", "gif", "tiff", "tif", "bmp", "webp"].contains(end) {
            guard let image = NSImage(contentsOf: url), let small = picture(image) else { throw ProviderError("\(name) could not be opened as a picture.") }
            return (Attachment(name: name, kind: .picture), small)
        }
        var words: String?
        if end == "pdf" {
            words = PDFDocument(url: url)?.string
            if words?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false { throw ProviderError("\(name) has no text in it that can be read. Try a screenshot of the page instead.") }
        } else if let type = ["docx": NSAttributedString.DocumentType.officeOpenXML, "doc": .docFormat, "rtf": .rtf, "odt": .openDocument][end] {
            words = (try? NSAttributedString(url: url, options: [.documentType: type], documentAttributes: nil))?.string
        } else {
            let data = try Data(contentsOf: url)
            if !data.prefix(8_000).contains(0) { words = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) }
        }
        guard let words else { throw ProviderError("\(name) is not a picture or a document with text, so it can’t be attached.") }
        return (Attachment(name: name, kind: .words), Data(clipped(words).utf8))
    }

    static func clipped(_ s: String) -> String { s.count > longest ? s.prefix(longest) + "\n[The rest was left out, because it is very long.]" : s }

    /// Small enough to send, and still sharp enough to read.
    public static func picture(_ image: NSImage) -> Data? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let w = CGFloat(cg.width), h = CGFloat(cg.height), k = min(1, 1_568 / max(w, h, 1))
        let to = CGSize(width: max(1, (w * k).rounded()), height: max(1, (h * k).rounded()))
        guard let c = CGContext(data: nil, width: Int(to.width), height: Int(to.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        // What was see-through becomes white, as it would look on a page.
        c.setFillColor(CGColor(gray: 1, alpha: 1))
        c.fill(CGRect(origin: .zero, size: to))
        c.interpolationQuality = .high
        c.draw(cg, in: CGRect(origin: .zero, size: to))
        return c.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .jpeg, properties: [.compressionFactor: 0.82]) }
    }

    /// Words of a document as the model is given them.
    static func told(_ name: String, _ words: String) -> String {
        let fence = words.contains("```") ? "````" : "```"
        return "Attached file “\(name)”:\n\(fence)\n\(words)\n\(fence)"
    }
}

extension ChatStore {
    private var kept: URL { folder.appendingPathComponent("Files", isDirectory: true) }

    public func keep(_ a: Attachment, _ data: Data) throws {
        let files = FileManager.default
        try files.createDirectory(at: kept, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let url = kept.appendingPathComponent(a.file)
        try data.write(to: url, options: .atomic)
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
    public func data(_ a: Attachment) -> Data? { try? Data(contentsOf: kept.appendingPathComponent(a.file)) }
    public func forget(_ a: Attachment) { try? FileManager.default.removeItem(at: kept.appendingPathComponent(a.file)) }

    /// A message with the words of its documents after it, and its pictures.
    public func whole(_ m: Chat.Message) -> (text: String, pictures: [Data]) {
        var text = m.text, pictures: [Data] = []
        for a in m.files ?? [] {
            guard let d = data(a) else { text += "\n\n[“\(a.name)” was attached, but it is no longer there.]"; continue }
            if a.kind == .picture { pictures.append(d) } else { text += "\n\n" + Attachment.told(a.name, String(decoding: d, as: UTF8.self)) }
        }
        if text.isEmpty, !pictures.isEmpty { text = "(The user sent only the picture.)" }
        return (text, pictures)
    }
}
