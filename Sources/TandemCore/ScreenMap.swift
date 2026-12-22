import CoreGraphics
import Foundation

/// One thing on screen the model can refer to by number.
public struct ScreenElement: Equatable, Sendable {
    public var id: Int
    public var role: String
    public var label: String
    public var value: String
    public var state: String
    /// Global screen points, origin at the top left of the main display.
    public var frame: CGRect

    public init(id: Int, role: String, label: String, value: String = "", state: String = "", frame: CGRect) {
        self.id = id; self.role = role; self.label = label; self.value = value; self.state = state; self.frame = frame
    }
}

/// What the model is told about the screen. Coordinates it sees are in `size` units,
/// which match the pixels of any frame sent along with it.
public struct ScreenMap: Sendable {
    public var app: String
    public var bundleID: String
    public var window: String
    public var display: CGRect
    public var size: CGSize
    public var elements: [ScreenElement]
    public var menus: [String]
    public var displayCount: Int
    public var truncated: Bool
    public var selection = ""
    /// Other apps that are running. Only their names are known.
    public var others: [String] = []

    public init(app: String, bundleID: String = "", window: String, display: CGRect, size: CGSize,
                elements: [ScreenElement], menus: [String] = [], displayCount: Int = 1, truncated: Bool = false) {
        self.app = app; self.bundleID = bundleID; self.window = window; self.display = display; self.size = size
        self.elements = elements; self.menus = menus; self.displayCount = displayCount; self.truncated = truncated
    }

    public func element(_ id: Int) -> ScreenElement? { elements.first { $0.id == id } }

    /// The smallest element under a global point.
    public func element(at p: CGPoint) -> ScreenElement? {
        elements.filter { $0.frame.contains(p) }.min { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
    }

    public func toScreen(_ p: CGPoint) -> CGPoint {
        let x = min(max(p.x, 0), size.width - 1), y = min(max(p.y, 0), size.height - 1)
        return CGPoint(x: display.minX + x * display.width / size.width,
                       y: display.minY + y * display.height / size.height)
    }

    public func toModel(_ p: CGPoint) -> CGPoint {
        CGPoint(x: (p.x - display.minX) * size.width / display.width,
                y: (p.y - display.minY) * size.height / display.height)
    }

    func line(_ e: ScreenElement) -> String {
        let c = toModel(CGPoint(x: e.frame.midX, y: e.frame.midY))
        var s = "\(e.id) \(e.role)"
        if !e.label.isEmpty { s += " \"\(Self.clean(e.label, 80))\"" }
        if !e.value.isEmpty, e.value != e.label { s += " =\"\(Self.clean(e.value, 120))\"" }
        if !e.state.isEmpty { s += " (\(e.state))" }
        return s + " @\(Int(c.x)),\(Int(c.y))"
    }

    private var header: String {
        var s = "APP \(Self.clean(app, 60)) | WINDOW \(Self.clean(window, 100)) | SCREEN \(Int(size.width))x\(Int(size.height))"
        if displayCount > 1 { s += " | \(displayCount) DISPLAYS" }
        if !others.isEmpty { s += "\nALSO OPEN, not shown here: " + others.map { Self.clean($0, 40) }.joined(separator: ", ") }
        if !selection.isEmpty { s += "\nSELECTED TEXT \"\(Self.clean(selection, 1200))\"" }
        return s
    }

    public func describe() -> String {
        var out = [header]
        if !menus.isEmpty { out.append("MENUS " + menus.map { Self.clean($0, 80) }.joined(separator: ", ")) }
        out += elements.map(line)
        if truncated { out.append("(more elements not listed; scroll or use look)") }
        return out.joined(separator: "\n")
    }

    /// Only what changed since `old`, when that is meaningfully shorter than the whole map.
    public func describe(since old: ScreenMap?) -> String {
        guard let old, old.bundleID == bundleID, old.display == display, old.size == size,
              old.window == window, old.menus == menus, old.selection == selection else { return describe() }
        let before = Dictionary(old.elements.map { ($0.id, old.line($0)) }, uniquingKeysWith: { a, _ in a })
        let ids = Set(elements.map(\.id))
        let changed = elements.map(line).enumerated().filter { before[elements[$0.offset].id] != $0.element }.map(\.element)
        let gone = old.elements.map(\.id).filter { !ids.contains($0) }
        guard changed.count * 2 < max(elements.count, 1) else { return describe() }
        var out = [header]
        if changed.isEmpty, gone.isEmpty, old.window == window { out.append("NO CHANGE since the last screen") } else {
            out.append("CHANGES (all other elements are as before)")
            out += changed
            if !gone.isEmpty { out.append("GONE " + gone.map(String.init).joined(separator: " ")) }
        }
        return out.joined(separator: "\n")
    }

    /// A shorter map for models that read slowly. Keeps what the request mentions, then the focused
    /// field and controls, then plain text, always in reading order.
    public func trimmed(to limit: Int, for request: String) -> ScreenMap {
        guard elements.count > limit else { return self }
        let wanted = Set(Self.words(request).filter { $0.count > 2 })
        func rank(_ e: ScreenElement) -> Int {
            if !wanted.isDisjoint(with: Self.words(e.label)) { return 0 }
            if e.state.contains("focused") || ["field", "textarea", "search", "combobox"].contains(e.role) { return 1 }
            if e.label.isEmpty { return 5 }
            if e.role == "text" || e.role == "image" { return 4 }
            return e.role == "popup" || e.role == "menubutton" ? 3 : 2
        }
        let keep = Set(elements.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }
            .prefix(limit).map(\.element.id))
        var m = self
        m.elements = elements.filter { keep.contains($0.id) }
        m.truncated = true
        return m
    }

    private static func words(_ s: String) -> [String] {
        s.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    static func clean(_ s: String, _ limit: Int) -> String {
        let flat = s.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
            .replacingOccurrences(of: "\"", with: "'")
        return flat.count > limit ? flat.prefix(limit - 1) + "…" : flat
    }
}
