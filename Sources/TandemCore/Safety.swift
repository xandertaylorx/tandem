import Foundation

/// Decides which actions need the user's OK. The check runs in the app, on the real target,
/// so neither the model nor text on a page can talk its way past it.
public enum Safety {
    public struct Context: Sendable {
        public var bundleID: String
        public var window: String
        public var targetLabel: String
        public var focusedLabel: String
        public init(bundleID: String, window: String = "", targetLabel: String = "", focusedLabel: String = "") {
            self.bundleID = bundleID; self.window = window
            self.targetLabel = targetLabel; self.focusedLabel = focusedLabel
        }
    }

    /// Apps that are never captured, read or controlled.
    public static let alwaysBlocked: Set<String> = [
        "com.apple.keychainaccess", "com.apple.Passwords", "com.apple.SecurityAgent",
        // System permission dialogs are for the person to answer.
        "com.apple.UserNotificationCenter", "com.apple.LocalAuthentication.UIAgent", "com.1password.1password",
        "com.agilebits.onepassword7", "com.bitwarden.desktop", "com.dashlane.dashlanephonefinal",
        "com.lastpass.LastPass", "org.keepassxc.keepassxc", "com.callpod.keepermac.lite", "me.proton.pass.electron",
    ]

    static let messaging: Set<String> = [
        "com.apple.MobileSMS", "com.apple.mail", "com.tinyspeck.slackmacgap", "com.hnc.Discord",
        "net.whatsapp.WhatsApp", "ru.keepcoder.Telegram", "org.telegram.desktop", "com.microsoft.teams2",
        "com.microsoft.Outlook", "org.whispersystems.signal-desktop", "com.facebook.archon",
    ]

    static let terminals: Set<String> = [
        "com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "com.mitchellh.ghostty",
        "net.kovidgoyal.kitty", "org.alacritty", "com.github.wez.wezterm", "com.apple.ScriptEditor2",
    ]

    /// The reason given for anything that leaves the Mac.
    public static let sends = "send or publish something"

    private static let verbs: [(Set<String>, String)] = [
        (["send", "reply", "post", "publish", "tweet", "submit", "share", "forward"], sends),
        (["delete", "remove", "erase", "trash", "discard", "empty", "uninstall", "destroy", "wipe", "reset"],
         "delete something"),
        (["buy", "pay", "purchase", "order", "checkout", "subscribe", "transfer", "donate", "bid", "book"],
         "spend money or commit to a purchase"),
        (["allow", "authorize", "grant", "install", "approve", "accept", "agree"], "grant access or accept terms"),
    ]
    private static let phrases = [("check out", "spend money or commit to a purchase"),
                                  ("move to bin", "delete something"), ("sign out", "sign you out"),
                                  ("log out", "sign you out")]
    private static let composers = ["message", "reply", "comment", "compose", "chat", "tweet", "post"]

    /// The reason an action needs approval, or nil when it can just run.
    public static func reason(for command: Command, in c: Context) -> String? {
        if c.bundleID == "com.apple.systempreferences", c.window.localizedCaseInsensitiveContains("privacy"),
           command.controlsMac {
            if case .scroll = command { return nil }
            return "change privacy or security settings"
        }
        switch command {
        case .click(_, let kind):
            return kind == .right ? nil : labelReason(c.targetLabel)
        case .menu(let path):
            return labelReason(path.last ?? "")
        case .drag:
            return labelReason(c.targetLabel)
        case .stroke:
            return "draw directly in the open document"
        case .fill(_, let s):
            return labelReason(c.targetLabel) ?? (s.contains(where: \.isNewline) ? "submit the field" : nil)
        case .type(let s), .replaceText(_, let s):
            return s.contains(where: \.isNewline) ? submitReason(c) : nil
        case .key(let k), .hold(let k, _):
            guard let combo = KeyCombo(k) else { return nil }
            if terminals.contains(c.bundleID), combo.key == "v", combo.flags.contains(.maskCommand) {
                return "paste and possibly run commands"
            }
            if combo.key == "return" { return submitReason(c, modified: combo.flags.contains(.maskCommand)) }
            if combo.key == "delete", combo.flags.contains(.maskCommand), focusedIsList(c) { return "delete something" }
            if c.bundleID == "com.apple.mail", combo.key == "d",
               combo.flags.contains(.maskCommand), combo.flags.contains(.maskShift) { return sends }
            if combo.key == "space" || combo.key == "escape" { return combo.key == "space" ? labelReason(c.focusedLabel) : nil }
            return nil
        case .confirm(let what): return what
        default: return nil
        }
    }

    private static func focusedIsList(_ c: Context) -> Bool {
        // In a text field Cmd+Delete only clears a line; in Finder, Mail and Photos it deletes items.
        ["com.apple.finder", "com.apple.mail", "com.apple.Photos", "com.apple.Notes"].contains(c.bundleID)
    }

    private static func submitReason(_ c: Context, modified: Bool = false) -> String? {
        if terminals.contains(c.bundleID) { return "run a command or script" }
        if messaging.contains(c.bundleID), c.bundleID != "com.apple.mail" || modified { return sends }
        let label = c.focusedLabel.lowercased()
        if composers.contains(where: { words(label).contains($0) }) { return sends }
        return labelReason(c.focusedLabel)
    }

    static func labelReason(_ label: String) -> String? {
        // Long text is content that happens to contain a verb, not a control named after it.
        let w = words(label)
        guard !w.isEmpty, w.count <= 8 else { return nil }
        for (set, reason) in verbs where w.contains(where: set.contains) { return reason }
        let text = w.joined(separator: " ")
        return phrases.first { text.contains($0.0) }?.1
    }

    private static func words(_ s: String) -> [String] {
        s.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// Only ordinary web and mail links may be opened.
    public static func safeURL(_ text: String) -> URL? {
        let hasScheme = text.contains("://") || text.hasPrefix("mailto:")
        guard let url = URL(string: hasScheme ? text : "https://" + text),
              let scheme = url.scheme?.lowercased(), ["https", "http", "mailto"].contains(scheme),
              scheme == "mailto" || url.host?.isEmpty == false else { return nil }
        return url
    }
}
