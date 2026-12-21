import CoreGraphics

/// The key held down to talk from any app: a modifier on its own, or any other key or combination.
/// Keyboards differ and other apps take keys too, so it is set by pressing it.
public struct TalkKey: Equatable, Sendable {
    public let code: UInt16
    /// The modifiers held with it. Nothing for a modifier on its own.
    public let modifiers: CGEventFlags
    public let name: String

    public static let rightCommand = TalkKey(modifier: 54)!
    private static let counted: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate, .maskShift]
    private static let alone: [UInt16: (flag: CGEventFlags, name: String)] = [
        54: (.maskCommand, "Right ⌘"), 55: (.maskCommand, "Left ⌘"), 62: (.maskControl, "Right Ctrl"), 59: (.maskControl, "Left Ctrl"),
        61: (.maskAlternate, "Right ⌥ (Alt)"), 58: (.maskAlternate, "Left ⌥ (Alt)"),
    ]
    private static let named: [UInt16: String] = [
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
        105: "F13", 107: "F14", 113: "F15", 106: "F16", 64: "F17", 79: "F18", 80: "F19", 90: "F20",
        114: "Insert", 115: "Home", 119: "End", 116: "Page Up", 121: "Page Down", 117: "Delete",
    ]
    private static let plain: [UInt16: String] = [49: "Space", 36: "Return", 48: "Tab", 51: "Backspace", 123: "←", 124: "→", 125: "↓", 126: "↑"]

    /// A modifier held by itself.
    public init?(modifier code: UInt16) {
        guard let m = Self.alone[code] else { return nil }
        self.code = code
        modifiers = []
        name = m.name
    }

    /// Any other key. One that types or edits needs ⌘, ⌃ or ⌥ with it, or it could no longer be used for that.
    public init?(key code: UInt16, modifiers held: CGEventFlags, typed: String) {
        let m = held.intersection(Self.counted)
        guard Self.alone[code] == nil, code != 53, Self.named[code] != nil || !m.isDisjoint(with: [.maskCommand, .maskControl, .maskAlternate]) else { return nil }
        let key = Self.named[code] ?? Self.plain[code] ?? typed.uppercased()
        guard !key.isEmpty else { return nil }
        self.code = code
        modifiers = m
        name = (m.contains(.maskControl) ? "⌃" : "") + (m.contains(.maskAlternate) ? "⌥" : "") + (m.contains(.maskShift) ? "⇧" : "")
            + (m.contains(.maskCommand) ? "⌘" : "") + key
    }

    public var isModifier: Bool { Self.alone[code] != nil }

    /// Whether this change of modifier keys is this key going down with nothing else held.
    public func pressed(code: UInt16, flags: CGEventFlags) -> Bool {
        guard code == self.code, let m = Self.alone[code] else { return false }
        return flags.intersection(Self.counted) == m.flag
    }

    public var saved: String { "\(code)|\(modifiers.rawValue)|\(name)" }

    public init?(saved: String) {
        let p = saved.split(separator: "|", maxSplits: 2).map(String.init)
        guard p.count == 3, let code = UInt16(p[0]), let raw = UInt64(p[1]) else { return nil }
        self.code = code
        modifiers = CGEventFlags(rawValue: raw)
        name = p[2]
    }
}
