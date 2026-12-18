import AppKit
import Carbon.HIToolbox
import TandemCore

enum Outcome: Equatable { case ok, failed(String) }

enum ActionSpeed: String, CaseIterable, Identifiable {
    case deliberate, balanced, fast
    var id: String { rawValue }
    /// How long the pointer takes to travel, so people can follow what is happening.
    var travel: Double { switch self { case .deliberate: return 0.4; case .balanced: return 0.12; case .fast: return 0 } }
    var pause: Double { switch self { case .deliberate: return 0.25; case .balanced: return 0.02; case .fast: return 0 } }
}

/// Carries out commands. Controls are pressed through Accessibility where possible, which is
/// instant and leaves the user's pointer alone; real events are the fallback.
@MainActor
final class Actuator {
    /// Marks events made here so they are not mistaken for the user's.
    nonisolated static let signature: Int64 = 0x54414E44

    private let ax: AXReader
    private let source = CGEventSource(stateID: .privateState)
    var speed: ActionSpeed = .balanced
    var showPointer: ((CGPoint, Double) -> Void)?

    init(ax: AXReader) { self.ax = ax }

    // MARK: Pointing

    /// The live position of a target. Controls can move between reading and acting.
    func locate(_ t: Target, in map: ScreenMap) async -> CGRect? {
        switch t {
        case .point(let p): let s = map.toScreen(p); return CGRect(x: s.x, y: s.y, width: 0, height: 0)
        case .rect(let r):
            let a = map.toScreen(r.origin), b = map.toScreen(CGPoint(x: r.maxX, y: r.maxY))
            return CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)
        case .element(let id):
            guard let ref = ax.element(id) else { return map.element(id)?.frame }
            guard let live = await ax.perform({ ref.frame }), live.width > 0 else { return nil }
            // Keep to the visible part of something partly scrolled away.
            if let seen = map.element(id)?.frame, live.contains(seen) { return seen }
            let visible = live.intersection(map.display)
            return visible.isNull ? nil : visible
        }
    }

    private func travel(to p: CGPoint) async {
        showPointer?(p, speed.travel)
        if speed.travel > 0 { try? await Task.sleep(for: .seconds(speed.travel)) }
    }

    func click(_ t: Target, _ kind: ClickKind, in map: ScreenMap) async -> Outcome {
        guard let f = await locate(t, in: map) else { return .failed("that element is gone") }
        let p = CGPoint(x: f.midX, y: f.midY)
        await travel(to: p)
        if kind == .single, case .element(let id) = t, let ref = ax.element(id), await press(ref) { return .ok }
        await mouseClick(p, kind)
        return .ok
    }

    /// Presses a control directly. Text fields are focused instead.
    private func press(_ ref: AXUIElement) async -> Bool {
        await ax.perform {
            AXUIElementSetMessagingTimeout(ref, 0.4)
            let role = ref.role
            if ["AXTextField", "AXTextArea", "AXSearchField", "AXComboBox"].contains(role) {
                guard AXUIElementSetAttributeValue(ref, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success else { return false }
                return ref.get(kAXFocusedAttribute) as? Bool == true
            }
            // Rows and cells often accept a press without doing anything, so they get a real click.
            guard !["AXRow", "AXCell", "AXStaticText", "AXImage", "AXHeading"].contains(role),
                  ref.actions.contains(kAXPressAction) else { return false }
            let r = AXUIElementPerformAction(ref, kAXPressAction as CFString)
            // A control that opens a menu does not answer until the menu closes. It did work.
            return r == .success || r == .cannotComplete
        }
    }

    private func mouseClick(_ p: CGPoint, _ kind: ClickKind) async {
        let home = CGEvent(source: nil)?.location
        let flags: CGEventFlags = kind == .shift ? .maskShift : kind == .command ? .maskCommand : []
        let button: CGMouseButton = kind == .right ? .right : .left
        let (down, up): (CGEventType, CGEventType) = kind == .right ? (.rightMouseDown, .rightMouseUp) : (.leftMouseDown, .leftMouseUp)
        mouse(.mouseMoved, p, button)
        try? await Task.sleep(for: .milliseconds(12))
        for n in 1...(kind == .double ? 2 : 1) {
            mouse(down, p, button, clicks: n, flags: flags)
            try? await Task.sleep(for: .milliseconds(12))
            mouse(up, p, button, clicks: n, flags: flags)
        }
        if let home {
            try? await Task.sleep(for: .milliseconds(25))
            mouse(.mouseMoved, home, .left)
        }
    }

    private func mouse(_ type: CGEventType, _ p: CGPoint, _ button: CGMouseButton, clicks: Int = 1, flags: CGEventFlags = []) {
        guard let e = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: p, mouseButton: button) else { return }
        if !flags.isEmpty { e.flags = flags }
        e.setIntegerValueField(.mouseEventClickState, value: Int64(clicks))
        post(e)
    }

    private func post(_ e: CGEvent) {
        e.setIntegerValueField(.eventSourceUserData, value: Self.signature)
        e.post(tap: .cghidEventTap)
    }

    func hover(_ t: Target, in map: ScreenMap) async -> Outcome {
        guard let f = await locate(t, in: map) else { return .failed("that element is gone") }
        let p = CGPoint(x: f.midX, y: f.midY)
        await travel(to: p)
        mouse(.mouseMoved, p, .left)
        return .ok
    }

    func drag(_ a: Target, _ b: Target, in map: ScreenMap) async -> Outcome {
        guard let from = await locate(a, in: map), let to = await locate(b, in: map) else { return .failed("that element is gone") }
        let p = CGPoint(x: from.midX, y: from.midY), q = CGPoint(x: to.midX, y: to.midY)
        await travel(to: p)
        mouse(.mouseMoved, p, .left)
        mouse(.leftMouseDown, p, .left)
        // Always let go, even if the task is stopped halfway.
        defer { mouse(.leftMouseUp, q, .left) }
        try? await Task.sleep(for: .milliseconds(60))
        let steps = max(12, Int(speed.travel * 90))
        for i in 1...steps {
            let k = CGFloat(i) / CGFloat(steps)
            let m = CGPoint(x: p.x + (q.x - p.x) * k, y: p.y + (q.y - p.y) * k)
            mouse(.leftMouseDragged, m, .left)
            showPointer?(m, 0)
            try? await Task.sleep(for: .milliseconds(8))
        }
        try? await Task.sleep(for: .milliseconds(60))
        return .ok
    }

    func scroll(_ d: ScrollDirection, _ amount: Int, at p: CGPoint) async -> Outcome {
        showPointer?(p, speed.travel)
        let home = CGEvent(source: nil)?.location
        mouse(.mouseMoved, p, .left)
        let far = d == .top || d == .bottom
        let steps = far ? 30 : min(max(amount, 1), 50)
        let size: Int32 = far ? 4000 : 60
        for _ in 0..<steps {
            let y: Int32 = [.up, .top].contains(d) ? size : [.down, .bottom].contains(d) ? -size : 0
            let x: Int32 = d == .left ? size : d == .right ? -size : 0
            if let e = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2, wheel1: y, wheel2: x, wheel3: 0) {
                e.location = p
                post(e)
            }
            try? await Task.sleep(for: .milliseconds(4))
        }
        if let home { mouse(.mouseMoved, home, .left) }
        return .ok
    }

    // MARK: Keyboard

    func key(_ text: String) async -> Outcome {
        guard let k = KeyCombo(text) else { return .failed("unknown key") }
        press(k.keyCode, k.flags)
        try? await Task.sleep(for: .milliseconds(8))
        return .ok
    }

    /// Keeps a key down, as games expect. It is always let go, even if the task is stopped.
    func hold(_ text: String, _ seconds: Double, allowed: () -> Bool) async -> Outcome {
        guard let k = KeyCombo(text) else { return .failed("unknown key") }
        func send(_ down: Bool, again: Bool = false) {
            guard let e = CGEvent(keyboardEventSource: source, virtualKey: k.keyCode, keyDown: down) else { return }
            e.flags = k.flags
            if again { e.setIntegerValueField(.keyboardEventAutorepeat, value: 1) }
            post(e)
        }
        send(true)
        defer { send(false) }
        let end = CFAbsoluteTimeGetCurrent() + seconds
        while CFAbsoluteTimeGetCurrent() < end {
            guard allowed() else { return .failed("the key was let go early") }
            try? await Task.sleep(for: .milliseconds(33))
            send(true, again: true)
        }
        return .ok
    }

    private func press(_ code: CGKeyCode, _ flags: CGEventFlags = []) {
        for down in [true, false] {
            guard let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { continue }
            e.flags = flags
            post(e)
        }
    }

    /// Types in small chunks. `allowed` is checked before each one so typing stops the moment
    /// the user takes over or the focus moves to a password field.
    func type(_ text: String, allowed: () async -> Bool) async -> Outcome {
        var chunk = ""
        func flush() {
            guard !chunk.isEmpty else { return }
            let units = Array(chunk.utf16)
            for down in [true, false] {
                guard let e = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down) else { continue }
                e.flags = []
                e.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                post(e)
            }
            chunk = ""
        }
        for c in text {
            if c == "\n" || c == "\t" {
                flush()
                try? await Task.sleep(for: .milliseconds(6))
                press(c == "\n" ? CGKeyCode(kVK_Return) : CGKeyCode(kVK_Tab))
                try? await Task.sleep(for: .milliseconds(6))
            } else {
                if chunk.utf16.count + c.utf16.count > 16 {
                    guard await allowed() else { return .failed("typing was interrupted") }
                    flush()
                    try? await Task.sleep(for: .milliseconds(4))
                }
                chunk.append(c)
            }
        }
        guard await allowed() else { return .failed("typing was interrupted") }
        flush()
        try? await Task.sleep(for: .milliseconds(8))
        return .ok
    }

    // MARK: Apps and menus

    func open(app name: String) async -> Outcome {
        guard let url = Apps.find(name) else { return .failed("there is no app called \(name)") }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        do {
            let app = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
            for _ in 0..<150 where NSWorkspace.shared.frontmostApplication?.processIdentifier != app.processIdentifier {
                try? await Task.sleep(for: .milliseconds(20))
            }
            // In front is not yet ready: there is nothing to read until its window is up.
            for _ in 0..<75 where Displays.frontWindow(app.processIdentifier) == nil { try? await Task.sleep(for: .milliseconds(20)) }
            return .ok
        } catch { return .failed(error.localizedDescription) }
    }

    func menu(_ path: [String], pid: pid_t) async -> Outcome {
        await ax.perform {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.6)
            guard var node = app.child(kAXMenuBarAttribute) else { return .failed("this app has no menu bar") }
            func normal(_ s: String) -> String {
                s.lowercased().replacingOccurrences(of: "...", with: "").replacingOccurrences(of: "…", with: "")
                    .trimmingCharacters(in: .whitespaces)
            }
            for (i, name) in path.enumerated() {
                var items = node.elements(kAXChildrenAttribute)
                if i > 0, let m = items.first, m.role == kAXMenuRole { items = m.elements(kAXChildrenAttribute) }
                let titles = items.map { normal($0.text(kAXTitleAttribute) ?? "") }
                guard let n = titles.firstIndex(of: normal(name)) ?? titles.firstIndex(where: { $0.hasPrefix(normal(name)) }) else {
                    let have = titles.filter { !$0.isEmpty }.prefix(40).joined(separator: ", ")
                    return .failed("no menu item “\(name)”. Available: \(have)")
                }
                node = items[n]
            }
            if node.get(kAXEnabledAttribute) as? Bool == false { return .failed("that menu item is disabled") }
            let r = AXUIElementPerformAction(node, kAXPressAction as CFString)
            return r == .success || r == .cannotComplete ? .ok : .failed("the menu item did not respond")
        }
    }
}

/// Finds installed apps by name.
enum Apps {
    private static var cache: [String: URL] = [:]

    static func find(_ name: String) -> URL? {
        let want = normal(name)
        guard !want.isEmpty else { return nil }
        if let u = cache[want], FileManager.default.fileExists(atPath: u.path) { return u }
        if cache.isEmpty || cache[want] == nil { index() }
        if let u = cache[want] { return u }
        let close = cache.keys.filter { $0.hasPrefix(want) || $0.hasSuffix(" " + want) }
        return close.min { $0.count < $1.count }.flatMap { cache[$0] }
    }

    private static func normal(_ s: String) -> String {
        s.lowercased().replacingOccurrences(of: ".app", with: "").trimmingCharacters(in: .whitespaces)
    }

    private static func index() {
        let home = NSHomeDirectory()
        for dir in ["/System/Library/CoreServices/Applications", "/System/Applications/Utilities", "/System/Applications",
                    "/Applications/Utilities", "/Applications", home + "/Applications", "/System/Volumes/Preboot/Cryptexes/App/System/Applications"] {
            for item in (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [] where item.hasSuffix(".app") {
                cache[normal(item)] = URL(fileURLWithPath: dir).appendingPathComponent(item)
            }
        }
        cache["finder"] = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
        if let s = cache["system settings"] { cache["settings"] = s; cache["system preferences"] = s }
        if let s = cache["google chrome"] { cache["chrome"] = s }
        if let s = cache["visual studio code"] { cache["vs code"] = s; cache["vscode"] = s }
    }
}
