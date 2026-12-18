import CoreGraphics
import Foundation

/// A key press such as `cmd+shift+t`, resolved to a virtual key code.
public struct KeyCombo: Equatable, Sendable {
    public let keyCode: CGKeyCode
    public let flags: CGEventFlags
    public let key: String

    public init?(_ text: String) {
        var flags: CGEventFlags = []
        var parts = text.lowercased().components(separatedBy: "+")
        if text.hasSuffix("++") { parts = parts.dropLast(2) + ["="]; flags.insert(.maskShift) }
        guard let key = parts.popLast(), let code = Self.codes[Self.aliases[key] ?? key] else { return nil }
        for m in parts {
            switch m {
            case "cmd", "command", "meta", "super": flags.insert(.maskCommand)
            case "shift": flags.insert(.maskShift)
            case "opt", "option", "alt": flags.insert(.maskAlternate)
            case "ctrl", "control": flags.insert(.maskControl)
            case "fn": flags.insert(.maskSecondaryFn)
            default: return nil
            }
        }
        keyCode = code
        self.flags = flags
        self.key = Self.aliases[key] ?? key
    }

    static let aliases = [
        "enter": "return", "esc": "escape", "backspace": "delete", "del": "delete", "spacebar": "space",
        "arrowup": "up", "arrowdown": "down", "arrowleft": "left", "arrowright": "right",
        "pgup": "pageup", "pgdn": "pagedown", "plus": "=", "minus": "-", "comma": ",", "period": ".", "slash": "/",
    ]

    static let codes: [String: CGKeyCode] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12,
        "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23,
        "=": 24, "9": 25, "7": 26, "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34,
        "p": 35, "return": 36, "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44,
        "n": 45, "m": 46, ".": 47, "tab": 48, "space": 49, "`": 50, "delete": 51, "escape": 53,
        "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98, "f8": 100, "f9": 101,
        "f10": 109, "f11": 103, "f12": 111, "home": 115, "pageup": 116, "forwarddelete": 117, "end": 119,
        "pagedown": 121, "left": 123, "right": 124, "down": 125, "up": 126,
    ]
}
