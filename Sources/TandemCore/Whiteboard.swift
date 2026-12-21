import Foundation

/// Apps and sites that are themselves for drawing. “Draw” there usually means on the page, not over it.
public enum Whiteboard {
    public static func isOne(app: String, window: String) -> Bool {
        let app = app.lowercased(), window = window.lowercased()
        return ["freeform", "figjam", "miro", "excalidraw", "tldraw"].contains { app.contains($0) }
            || ["excalidraw", "tldraw", "figjam", "miro.com", "| miro", "- miro", "canva whiteboard", "microsoft whiteboard"].contains { window.contains($0) }
    }

    /// Whether a request is about the page. “Sketch me a cat” is not.
    public static func meant(by request: String) -> Bool {
        let last = request.components(separatedBy: "\nUSER: ").last ?? request
        let words = last.components(separatedBy: "\n(Spoken")[0].lowercased()
        return words.range(of: #"\b(here|white ?board|website|web page|page|canvas|site|excalidraw|tldraw|miro|freeform|figjam)\b"#, options: .regularExpression) != nil
    }

    public static let note = """
    IN FRONT: a whiteboard. To put something on it use its own tools, never sketch, board, flow, rect or write. \
    First click an empty part of its canvas once by x,y, so it has the keyboard. In Excalidraw and tldraw a labelled box is these five lines, repeated for each box, and an arrow is key a then drag:
    key r
    drag 420,300 to 600,380
    key return
    type Data
    key escape
    Give every box its words. Keep 60 or more between boxes, and stay inside the empty part of the canvas.
    """
}
