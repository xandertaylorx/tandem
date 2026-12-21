import CoreGraphics

/// The key held down to talk from any app. Not every keyboard has a right ⌘, and not every one has a right ⌃.
public enum TalkKey: String, CaseIterable, Identifiable, Sendable {
    case either, command, control, option
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .either: return "Right ⌘ or right Ctrl"
        case .command: return "Right ⌘"
        case .control: return "Right Ctrl"
        case .option: return "Right ⌥ (Alt)"
        }
    }

    private var keys: [(code: UInt16, flag: CGEventFlags)] {
        switch self {
        case .either: return [(54, .maskCommand), (62, .maskControl)]
        case .command: return [(54, .maskCommand)]
        case .control: return [(62, .maskControl)]
        case .option: return [(61, .maskAlternate)]
        }
    }

    /// Whether this change of modifier keys is the talk key going down with nothing else held.
    public func pressed(code: UInt16, flags: CGEventFlags) -> Bool {
        let held = flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift])
        return keys.contains { $0.code == code && $0.flag == held }
    }
}
