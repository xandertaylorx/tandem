import AppKit
import ApplicationServices
import TandemCore

struct AXKey: Hashable, @unchecked Sendable {
    let element: AXUIElement
    static func == (a: AXKey, b: AXKey) -> Bool { CFEqual(a.element, b.element) }
    func hash(into h: inout Hasher) { h.combine(CFHash(element)) }
}

extension AXUIElement {
    func get(_ name: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(self, name as CFString, &v) == .success ? v : nil
    }
    func text(_ name: String) -> String? { get(name) as? String }
    func elements(_ name: String) -> [AXUIElement] { get(name) as? [AXUIElement] ?? [] }
    func child(_ name: String) -> AXUIElement? {
        guard let v = get(name), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }
    var role: String { text(kAXRoleAttribute) ?? "" }
    var frame: CGRect? {
        guard let p = Self.point(get(kAXPositionAttribute)), let s = Self.size(get(kAXSizeAttribute)) else { return nil }
        return CGRect(origin: p, size: s)
    }
    var actions: [String] {
        var names: CFArray?
        return AXUIElementCopyActionNames(self, &names) == .success ? names as? [String] ?? [] : []
    }
    static func point(_ v: CFTypeRef?) -> CGPoint? {
        guard let v, CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
        var p = CGPoint.zero
        return AXValueGetValue(v as! AXValue, .cgPoint, &p) ? p : nil
    }
    static func size(_ v: CFTypeRef?) -> CGSize? {
        guard let v, CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
        var s = CGSize.zero
        return AXValueGetValue(v as! AXValue, .cgSize, &s) ? s : nil
    }
}

/// Reads the front app's controls into a numbered list. Numbers are stable: the same control
/// keeps its number from one read to the next, so drawings and follow-up commands stay valid.
final class AXReader: @unchecked Sendable {
    struct Result: Sendable {
        var window = ""
        var windowFrame: CGRect?
        var elements: [ScreenElement] = []
        var menus: [String] = []
        var truncated = false
        var selection = ""
    }

    private let queue = DispatchQueue(label: "tandem.ax", qos: .userInteractive)
    private let lock = NSLock()
    private var ids: [AXKey: Int] = [:]
    private var refs: [Int: AXUIElement] = [:]
    private var textIDs: [String: Int] = [:]
    private var nextID = 1
    private var prepared: Set<pid_t> = []

    static var allowed: Bool { AXIsProcessTrusted() }

    func reset() { lock.withLock { ids = [:]; refs = [:]; textIDs = [:]; nextID = 1 } }
    func element(_ id: Int) -> AXUIElement? { lock.withLock { refs[id] } }

    func newID() -> Int { lock.withLock { defer { nextID += 1 }; return nextID } }

    private func id(for e: AXUIElement) -> Int {
        lock.withLock {
            if let n = ids[AXKey(element: e)] { return n }
            defer { nextID += 1 }
            ids[AXKey(element: e)] = nextID
            refs[nextID] = e
            return nextID
        }
    }

    /// Numbers for text found by recognition, keyed by what it says and roughly where it is.
    func id(forText text: String, at frame: CGRect) -> Int {
        lock.withLock {
            let key = "\(text)|\(Int(frame.midX / 24))|\(Int(frame.midY / 16))"
            if let n = textIDs[key] { return n }
            defer { nextID += 1 }
            textIDs[key] = nextID
            return nextID
        }
    }

    /// Chromium and Electron apps build their accessibility tree only when asked.
    func prepare(_ pid: pid_t) {
        guard lock.withLock({ prepared.insert(pid).inserted }) else { return }
        queue.async {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.5)
            AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        }
    }

    /// Whether the page in a browser's front window has arrived: loaded, with something on it.
    /// Returns nil where there is no web page to ask.
    func pageReady(pid: pid_t) async -> Bool? {
        await perform {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.3)
            guard let window = app.child(kAXFocusedWindowAttribute) else { return nil }
            var level = [window], page: AXUIElement?
            for _ in 0..<14 where page == nil {
                page = level.first { $0.role == "AXWebArea" }
                level = Array(level.flatMap { $0.elements(kAXChildrenAttribute) }.prefix(60))
            }
            guard let page else { return nil }
            if let p = page.get("AXLoadingProgress") as? Double, p < 1 { return false }
            if let loaded = page.get("AXLoaded") as? Bool, !loaded { return false }
            // Count what is there, stopping early: an empty shell is not a page yet.
            var queue = [page], links = 0, seen = 0
            while !queue.isEmpty, seen < 900, links < 4 {
                let e = queue.removeFirst()
                seen += 1
                if ["AXLink", "AXButton", "AXTextField", "AXStaticText"].contains(e.role) { links += 1 } else { queue += e.elements(kAXChildrenAttribute) }
            }
            return links >= 4
        }
    }

    func read(pid: pid_t, display: CGRect) async -> Result {
        await withCheckedContinuation { c in
            queue.async { c.resume(returning: self.readNow(pid, display)) }
        }
    }

    // MARK: Walking the tree

    private struct Walk {
        var out: [ScreenElement] = []
        var visited = 0
        var deadline: CFAbsoluteTime
        var truncated = false
        var full: Bool { out.count >= 320 || visited >= 5_000 || CFAbsoluteTimeGetCurrent() > deadline }
    }

    private static let attributes = [
        kAXRoleAttribute, kAXSubroleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute,
        kAXPositionAttribute, kAXSizeAttribute, kAXEnabledAttribute, kAXFocusedAttribute, kAXSelectedAttribute,
        kAXChildrenAttribute, kAXPlaceholderValueAttribute, kAXHelpAttribute,
    ] as CFArray

    private static let controls: [String: String] = [
        "AXButton": "button", "AXLink": "link", "AXTextField": "field", "AXTextArea": "textarea",
        "AXSearchField": "search", "AXCheckBox": "checkbox", "AXRadioButton": "radio", "AXPopUpButton": "popup",
        "AXMenuButton": "menubutton", "AXComboBox": "combobox", "AXSlider": "slider", "AXMenuItem": "menuitem",
        "AXMenuBarItem": "menu", "AXDisclosureTriangle": "disclosure", "AXIncrementor": "stepper", "AXSwitch": "switch",
        "AXTab": "tab", "AXColorWell": "colorwell", "AXRow": "row", "AXCell": "cell", "AXImage": "image",
        "AXStaticText": "text", "AXHeading": "heading", "AXDockItem": "dockitem",
    ]
    /// These are described by the text inside them, so that text is not listed again.
    private static let absorbing: Set<String> = ["AXButton", "AXLink", "AXRow", "AXCell", "AXMenuItem", "AXTab", "AXHeading",
                                                 "AXRadioButton", "AXCheckBox", "AXPopUpButton", "AXMenuButton"]

    private func readNow(_ pid: pid_t, _ display: CGRect) -> Result {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.4)
        var r = Result()
        if let focus = app.child(kAXFocusedUIElementAttribute),
           focus.text(kAXSubroleAttribute) != kAXSecureTextFieldSubrole,
           let text = focus.text(kAXSelectedTextAttribute) {
            r.selection = String(text.prefix(1200))
        }
        var walk = Walk(deadline: CFAbsoluteTimeGetCurrent() + 0.35)

        // An open menu is what the user sees first, so it goes first.
        if let menu = openMenu(app, pid) { visit(menu, clip: display, depth: 0, quiet: false, &walk) }

        let main = app.child(kAXFocusedWindowAttribute) ?? app.child(kAXMainWindowAttribute)
            ?? app.elements(kAXWindowsAttribute).first
        if let main {
            r.window = main.text(kAXTitleAttribute) ?? ""
            r.windowFrame = main.frame
            visit(main, clip: display, depth: 0, quiet: false, &walk)
        }
        for w in app.elements(kAXWindowsAttribute) where main.map({ !CFEqual($0, w) }) ?? true {
            let kind = w.text(kAXSubroleAttribute) ?? ""
            if kind == kAXDialogSubrole || kind == kAXSystemDialogSubrole || kind == kAXFloatingWindowSubrole {
                visit(w, clip: display, depth: 0, quiet: false, &walk)
            }
        }
        if let bar = app.child(kAXMenuBarAttribute) {
            r.menus = bar.elements(kAXChildrenAttribute).dropFirst().compactMap { $0.text(kAXTitleAttribute) }.filter { !$0.isEmpty }
        }
        r.elements = walk.out
        r.truncated = walk.truncated
        return r
    }

    /// Context menus and pop-ups live in their own window, outside the normal tree.
    private func openMenu(_ app: AXUIElement, _ pid: pid_t) -> AXUIElement? {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        guard let w = list?.first(where: { $0[kCGWindowOwnerPID as String] as? pid_t == pid
                                           && $0[kCGWindowLayer as String] as? Int == Int(CGWindowLevelForKey(.popUpMenuWindow)) }),
              let b = w[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: b) else { return nil }
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(app, Float(frame.midX), Float(frame.minY + 14), &hit) == .success else { return nil }
        var e = hit
        for _ in 0..<5 {
            guard let x = e else { return nil }
            if x.role == kAXMenuRole { return x }
            e = x.child(kAXParentAttribute)
        }
        return nil
    }

    private func visit(_ e: AXUIElement, clip: CGRect, depth: Int, quiet: Bool, _ walk: inout Walk) {
        if walk.full { walk.truncated = true; return }
        guard depth < 60 else { return }
        walk.visited += 1
        var raw: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(e, Self.attributes, [], &raw) == .success,
              let v = raw as? [AnyObject], v.count == 13 else { return }
        func string(_ i: Int) -> String { (v[i] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        let role = string(0), subrole = string(1)
        var inner = clip
        var frame: CGRect?
        if let p = AXUIElement.point(v[5]), let s = AXUIElement.size(v[6]) {
            let f = CGRect(origin: p, size: s)
            if s.width > 1, s.height > 1 {
                let seen = f.intersection(clip)
                if seen.isNull || seen.width < 2 || seen.height < 2 { return }
                frame = seen
                if ["AXScrollArea", "AXWebArea", "AXWindow", "AXSheet"].contains(role) { inner = seen }
            }
        }

        var quietInside = quiet
        if let kind = Self.controls[role], let frame {
            let secure = subrole == kAXSecureTextFieldSubrole
            var label = [string(2), string(3)].first { !$0.isEmpty } ?? ""
            var value = secure ? "" : Self.value(v[4])
            if role == "AXStaticText", label.isEmpty { label = value; value = "" }
            if label.isEmpty { label = string(11) }
            if label.isEmpty, Self.absorbing.contains(role) { label = innerText(e, 0) }
            if label.isEmpty { label = string(12) }
            if Self.absorbing.contains(role), !label.isEmpty { quietInside = true }

            var state: [String] = []
            if secure { state.append("password") }
            if (v[7] as? Bool) == false { state.append("disabled") }
            if (v[8] as? Bool) == true { state.append("focused") }
            if (v[9] as? Bool) == true { state.append("selected") }
            if ["AXCheckBox", "AXRadioButton", "AXSwitch"].contains(role) || subrole == "AXSwitch" || subrole == "AXToggle" {
                state.append(value == "1" ? "on" : "off")
                value = ""
            }
            let isText = role == "AXStaticText" || role == "AXHeading"
            let listed = isText ? !quiet && !label.isEmpty
                : role == "AXImage" ? !quiet && !label.isEmpty
                : ["AXRow", "AXCell"].contains(role) ? !quiet && !label.isEmpty
                : true
            if listed {
                walk.out.append(ScreenElement(id: id(for: e), role: secure ? "password" : subrole == "AXTabButton" ? "tab" : kind,
                                              label: label, value: value, state: state.joined(separator: ", "), frame: frame))
            }
            if isText || role == "AXTextArea" || role == "AXTextField" || role == "AXSlider" { return }
        }

        // Long lists report every row; only the visible ones matter.
        var children = v[10] as? [AXUIElement] ?? []
        if children.count > 40, ["AXTable", "AXOutline", "AXList"].contains(role) {
            let visible = e.elements(role == "AXList" ? kAXVisibleChildrenAttribute : kAXVisibleRowsAttribute)
            if !visible.isEmpty { children = visible }
        }
        for c in children { visit(c, clip: inner, depth: depth + 1, quiet: quietInside, &walk) }
    }

    private static func value(_ v: AnyObject) -> String {
        if let s = v as? String { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let n = v as? NSNumber { return n.stringValue }
        return ""
    }

    private func innerText(_ e: AXUIElement, _ depth: Int) -> String {
        guard depth < 5 else { return "" }
        var parts: [String] = []
        for c in e.elements(kAXChildrenAttribute).prefix(12) {
            let role = c.role
            let own = role == "AXStaticText" ? c.text(kAXValueAttribute) ?? c.text(kAXTitleAttribute)
                : role == "AXImage" ? c.text(kAXDescriptionAttribute) : nil
            let t = own ?? innerText(c, depth + 1)
            if !t.isEmpty { parts.append(t) }
            if parts.count >= 5 { break }
        }
        return parts.joined(separator: " ")
    }

    // MARK: Focus

    /// A coordinate can land on an icon inside a button. Prefer the actionable ancestor's label.
    func label(at point: CGPoint, pid: pid_t) async -> String {
        await perform {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.2)
            var hit: AXUIElement?
            guard AXUIElementCopyElementAtPosition(app, Float(point.x), Float(point.y), &hit) == .success else { return "" }
            var first = ""
            for _ in 0..<4 {
                guard let node = hit else { break }
                let role = node.role
                if ["AXWindow", "AXApplication", "AXWebArea"].contains(role) { break }
                let label = [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute]
                    .compactMap { node.text($0) }.first { !$0.isEmpty } ?? ""
                if !label.isEmpty {
                    if first.isEmpty { first = label }
                    if ["AXButton", "AXLink", "AXMenuItem", "AXCheckBox"].contains(role) { return label }
                }
                hit = node.child(kAXParentAttribute)
            }
            return first
        }
    }

    struct Focus: Sendable {
        var label = ""
        var secure = false
        var editable = false
        var identity: AXKey?
        var frame: CGRect?
    }

    func focus(pid: pid_t) async -> Focus {
        await withCheckedContinuation { c in
            queue.async {
                let app = AXUIElementCreateApplication(pid)
                AXUIElementSetMessagingTimeout(app, 0.3)
                guard let e = app.child(kAXFocusedUIElementAttribute) else { c.resume(returning: Focus()); return }
                let role = e.role
                let label = [kAXTitleAttribute, kAXDescriptionAttribute, kAXPlaceholderValueAttribute]
                    .compactMap { e.text($0) }.first { !$0.isEmpty } ?? ""
                c.resume(returning: Focus(label: label, secure: e.text(kAXSubroleAttribute) == kAXSecureTextFieldSubrole,
                                          editable: ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"].contains(role),
                                          identity: AXKey(element: e), frame: e.frame))
            }
        }
    }

    /// Select in the existing editor without disturbing the clipboard or replacing the entire document.
    func select(_ phrase: String, in pid: pid_t, expected: AXKey?) async -> Outcome {
        await mutate { cancelled in
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.3)
            guard !phrase.isEmpty, let field = app.child(kAXFocusedUIElementAttribute),
                  AXKey(element: field) == expected, field.text(kAXSubroleAttribute) != kAXSecureTextFieldSubrole,
                  let value = field.text(kAXValueAttribute) else { return .failed("focus a text editor first") }
            let text = value as NSString
            let match = text.range(of: phrase, options: .caseInsensitive)
            guard match.location != NSNotFound else { return .failed("that phrase was not found in the focused editor") }
            let tail = NSRange(location: NSMaxRange(match), length: text.length - NSMaxRange(match))
            guard text.range(of: phrase, options: .caseInsensitive, range: tail).location == NSNotFound else {
                return .failed("that phrase occurs more than once. Include a few surrounding words.")
            }
            var range = CFRange(location: match.location, length: match.length)
            guard !cancelled(), let axRange = AXValueCreate(.cfRange, &range),
                  AXUIElementSetAttributeValue(field, kAXSelectedTextRangeAttribute as CFString, axRange) == .success,
                  let selected = field.text(kAXSelectedTextAttribute),
                  selected.caseInsensitiveCompare(phrase) == .orderedSame else {
                return .failed("this editor could not select the exact phrase")
            }
            return .ok
        }
    }

    // A dispatch queue does not inherit the caller's Task cancellation state. Check again
    // immediately before a blocking AX write, including when lookup took several seconds.
    private final class Cancellation: @unchecked Sendable {
        private let lock = NSLock()
        private var stopped = false
        func cancel() { lock.withLock { stopped = true } }
        func check() -> Bool { lock.withLock { stopped } }
    }

    func mutate(_ work: @escaping @Sendable (() -> Bool) -> Outcome) async -> Outcome {
        let cancellation = Cancellation()
        return await withTaskCancellationHandler {
            await perform {
                guard !cancellation.check() else { return .failed("cancelled") }
                return work(cancellation.check)
            }
        } onCancel: { cancellation.cancel() }
    }

    /// Runs blocking accessibility work off the main thread.
    func perform<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { c in queue.async { c.resume(returning: work()) } }
    }
}
