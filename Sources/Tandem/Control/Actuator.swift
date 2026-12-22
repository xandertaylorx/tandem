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
    var canContinue: () -> Bool = { true }
    private var interrupted: Bool { Task.isCancelled || !canContinue() }
    private var stopped: Outcome { .failed("interrupted by the user or a change of app") }
    var blocked: Set<String> = Safety.alwaysBlocked

    /// ScreenCaptureKit omits private windows. A real mouse event would still hit them.
    private func permitsMouse(at p: CGPoint) async -> Bool {
        let pid: pid_t? = await ax.perform {
            let system = AXUIElementCreateSystemWide()
            AXUIElementSetMessagingTimeout(system, 0.2)
            var hit: AXUIElement?, owner: pid_t = 0
            guard AXUIElementCopyElementAtPosition(system, Float(p.x), Float(p.y), &hit) == .success,
                  let hit, AXUIElementGetPid(hit, &owner) == .success else { return nil }
            return owner
        }
        guard !interrupted else { return false }
        guard let pid else { return true }
        if pid == ProcessInfo.processInfo.processIdentifier { return false }
        guard let app = NSRunningApplication(processIdentifier: pid) else { return false }
        return !blocked.contains(app.bundleIdentifier ?? "")
    }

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
            guard map.element(id) != nil else { return nil }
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
        guard !interrupted else { return stopped }
        if kind == .single, case .element(let id) = t, let ref = ax.element(id), await press(ref) { return .ok }
        return await mouseClick(p, kind)
    }

    /// Presses a control directly. Text fields are focused instead.
    private func press(_ ref: AXUIElement) async -> Bool {
        let result = await ax.mutate { cancelled in
            AXUIElementSetMessagingTimeout(ref, 0.4)
            let role = ref.role
            if ["AXTextField", "AXTextArea", "AXSearchField", "AXComboBox"].contains(role) {
                guard !cancelled(), AXUIElementSetAttributeValue(ref, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success,
                      ref.get(kAXFocusedAttribute) as? Bool == true else { return .failed("focus unavailable") }
                return .ok
            }
            // Rows and cells often accept a press without doing anything, so they get a real click.
            guard !["AXRow", "AXCell", "AXStaticText", "AXImage", "AXHeading"].contains(role),
                  ref.actions.contains(kAXPressAction), !cancelled() else { return .failed("press unavailable") }
            let r = AXUIElementPerformAction(ref, kAXPressAction as CFString)
            // A control that opens a menu does not answer until the menu closes. It did work.
            return r == .success || r == .cannotComplete ? .ok : .failed("press failed")
        }
        return result == .ok
    }

    private func mouseClick(_ p: CGPoint, _ kind: ClickKind) async -> Outcome {
        guard !interrupted, await permitsMouse(at: p) else { return stopped }
        let home = CGEvent(source: nil)?.location
        let flags: CGEventFlags = kind == .shift ? .maskShift : kind == .command ? .maskCommand : []
        let button: CGMouseButton = kind == .right ? .right : .left
        let (down, up): (CGEventType, CGEventType) = kind == .right ? (.rightMouseDown, .rightMouseUp) : (.leftMouseDown, .leftMouseUp)
        mouse(.mouseMoved, p, button)
        try? await Task.sleep(for: .milliseconds(12))
        for n in 1...(kind == .double ? 2 : 1) {
            guard !interrupted else { return stopped }
            mouse(down, p, button, clicks: n, flags: flags)
            try? await Task.sleep(for: .milliseconds(12))
            mouse(up, p, button, clicks: n, flags: flags)
        }
        if let home {
            try? await Task.sleep(for: .milliseconds(25))
            if !interrupted { mouse(.mouseMoved, home, .left) }
        }
        return .ok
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
        guard !interrupted, await permitsMouse(at: p) else { return stopped }
        mouse(.mouseMoved, p, .left)
        return .ok
    }

    func drag(_ a: Target, _ b: Target, in map: ScreenMap) async -> Outcome {
        guard let from = await locate(a, in: map), let to = await locate(b, in: map) else { return .failed("that element is gone") }
        let p = CGPoint(x: from.midX, y: from.midY), q = CGPoint(x: to.midX, y: to.midY)
        return await stroke([p, q])
    }

    func stroke(_ points: [CGPoint]) async -> Outcome {
        guard points.count >= 2, let p = points.first else { return .failed("no drawing path") }
        await travel(to: p)
        guard !interrupted, let end = points.last, await permitsMouse(at: p), await permitsMouse(at: end) else { return stopped }
        mouse(.mouseMoved, p, .left)
        mouse(.leftMouseDown, p, .left)
        // On interruption release at the last actual point, never jump to the destination.
        var last = p
        defer { mouse(.leftMouseUp, last, .left) }
        try? await Task.sleep(for: .milliseconds(60))
        for q in points.dropFirst() {
            let a = last
            let distance = hypot(q.x - a.x, q.y - a.y)
            let steps = points.count == 2 ? max(12, Int(speed.travel * 90)) : min(60, max(1, Int(ceil(distance / 8))))
            for i in 1...steps {
                guard !interrupted else { return stopped }
                let k = CGFloat(i) / CGFloat(steps)
                last = CGPoint(x: a.x + (q.x - a.x) * k, y: a.y + (q.y - a.y) * k)
                mouse(.leftMouseDragged, last, .left)
                showPointer?(last, 0)
                try? await Task.sleep(for: .milliseconds(speed == .fast ? 4 : 8))
            }
        }
        try? await Task.sleep(for: .milliseconds(60))
        return .ok
    }

    func scroll(_ d: ScrollDirection, _ amount: Int, at p: CGPoint) async -> Outcome {
        guard !interrupted, await permitsMouse(at: p) else { return stopped }
        showPointer?(p, speed.travel)
        let home = CGEvent(source: nil)?.location
        mouse(.mouseMoved, p, .left)
        let far = d == .top || d == .bottom
        let steps = far ? 30 : min(max(amount, 1), 50)
        let size: Int32 = far ? 4000 : 60
        for _ in 0..<steps {
            guard !interrupted else { return stopped }
            let y: Int32 = [.up, .top].contains(d) ? size : [.down, .bottom].contains(d) ? -size : 0
            let x: Int32 = d == .left ? size : d == .right ? -size : 0
            if let e = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2, wheel1: y, wheel2: x, wheel3: 0) {
                e.location = p
                post(e)
            }
            try? await Task.sleep(for: .milliseconds(4))
        }
        if let home, !interrupted { mouse(.mouseMoved, home, .left) }
        return .ok
    }

    // MARK: Keyboard

    func key(_ text: String) async -> Outcome {
        guard !interrupted else { return stopped }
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
        guard allowed(), !interrupted else { return stopped }
        send(true)
        defer { send(false) }
        let end = CFAbsoluteTimeGetCurrent() + seconds
        while CFAbsoluteTimeGetCurrent() < end {
            guard allowed() else { return .failed("the key was let go early") }
            try? await Task.sleep(for: .milliseconds(33))
            guard allowed(), !interrupted else { return stopped }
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
            if c.isNewline || c == "\t" {
                guard await allowed(), !interrupted else { return stopped }
                flush()
                try? await Task.sleep(for: .milliseconds(6))
                guard await allowed(), !interrupted else { return stopped }
                press(c.isNewline ? CGKeyCode(kVK_Return) : CGKeyCode(kVK_Tab))
                // The next cell of a table takes a moment to be ready.
                try? await Task.sleep(for: .milliseconds(c == "\t" ? 30 : 6))
            } else {
                if chunk.utf16.count + c.utf16.count > 16 {
                    guard await allowed(), !interrupted else { return .failed("typing was interrupted") }
                    flush()
                    try? await Task.sleep(for: .milliseconds(4))
                }
                chunk.append(c)
            }
        }
        guard await allowed(), !interrupted else { return .failed("typing was interrupted") }
        flush()
        try? await Task.sleep(for: .milliseconds(8))
        return .ok
    }

    // MARK: Apps and menus

    func open(app name: String) async -> Outcome {
        guard let url = Apps.find(name) else { return .failed("there is no app called \(name)") }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        // Already up with a window: bringing it forward is all there is to do.
        if let app = Self.running(url), !app.isHidden, Displays.frontWindow(app.processIdentifier) != nil, app.activate() {
            for _ in 0..<20 {
                if NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier { return .ok }
                try? await Task.sleep(for: .milliseconds(10))
            }
        }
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

    private static func running(_ url: URL) -> NSRunningApplication? {
        guard let id = Bundle(url: url)?.bundleIdentifier else { return nil }
        return NSRunningApplication.runningApplications(withBundleIdentifier: id).first { !$0.isTerminated }
    }

    /// Asks an app to close, the same as choosing Quit. It can still stop to ask about unsaved work.
    /// Told where an app's window was, once the app really has closed.
    var onClosed: (CGRect) -> Void = { _ in }

    /// An app's front window, if it can be seen. Not when it fills a display or is behind something else.
    static func window(of pid: pid_t) -> CGRect? {
        let all = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []).filter { $0[kCGWindowLayer as String] as? Int == 0 }
        func frame(_ w: [String: Any]) -> CGRect { (w[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) } ?? .zero }
        guard let i = all.firstIndex(where: { $0[kCGWindowOwnerPID as String] as? pid_t == pid && frame($0).width > 120 && frame($0).height > 80 }) else { return nil }
        let r = frame(all[i]), screen = CGDisplayBounds(Displays.holding(r)), area = r.width * r.height
        guard r.width < screen.width || r.height < screen.height else { return nil }
        let covered = all[..<i].filter { $0[kCGWindowOwnerPID as String] as? pid_t != pid }.map { let c = frame($0).intersection(r); return c.isNull ? 0 : c.width * c.height }.max() ?? 0
        return covered < area * 0.4 ? r : nil
    }

    func quit(app name: String) async -> Outcome {
        guard let url = Apps.find(name) else { return .failed("there is no app called \(name)") }
        guard let app = Self.running(url) else { return .failed("\(name) is not open") }
        guard !interrupted else { return stopped }
        // Where it was, read before it goes.
        let frame = Self.window(of: app.processIdentifier)
        guard app.terminate() else { return .failed("\(name) did not accept the request to close") }
        for _ in 0..<60 where !app.isTerminated { try? await Task.sleep(for: .milliseconds(20)) }
        if app.isTerminated, let frame { onClosed(frame) }
        return app.isTerminated ? .ok : .failed("\(app.localizedName ?? name) has not closed yet. It may be asking about unsaved work")
    }

    /// The same keys as on the keyboard, so whatever is playing responds.
    func media(_ key: MediaKey) -> Outcome {
        guard !interrupted else { return stopped }
        let code = [MediaKey.louder: 0, .quieter: 1, .mute: 7, .play: 16, .next: 17, .previous: 18][key]!
        for _ in 0..<(key == .louder || key == .quieter ? 3 : 1) {
            for state in [0xA, 0xB] {
                let e = NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(state << 8)),
                                           timestamp: 0, windowNumber: 0, context: nil, subtype: 8, data1: code << 16 | state << 8, data2: -1)
                if let c = e?.cgEvent { post(c) }
            }
        }
        return .ok
    }

    func menu(_ path: [String], pid: pid_t) async -> Outcome {
        await ax.mutate { cancelled in
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.6)
            guard var node = app.child(kAXMenuBarAttribute) else { return .failed("this app has no menu bar") }
            func normal(_ s: String) -> String {
                s.lowercased().replacingOccurrences(of: "...", with: "").replacingOccurrences(of: "…", with: "")
                    .trimmingCharacters(in: .whitespaces)
            }
            for (i, name) in path.enumerated() {
                guard !cancelled() else { return .failed("cancelled") }
                var items = node.elements(kAXChildrenAttribute)
                if i > 0, let m = items.first, m.role == kAXMenuRole { items = m.elements(kAXChildrenAttribute) }
                let titles = items.map { normal($0.text(kAXTitleAttribute) ?? "") }
                guard let n = titles.firstIndex(of: normal(name)) else {
                    let have = titles.filter { !$0.isEmpty }.prefix(40).joined(separator: ", ")
                    return .failed("no menu item “\(name)”. Available: \(have)")
                }
                node = items[n]
            }
            if node.get(kAXEnabledAttribute) as? Bool == false { return .failed("that menu item is disabled") }
            guard !cancelled() else { return .failed("cancelled") }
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
        // Listing folders on every half-heard word would add up.
        if cache.isEmpty || Date().timeIntervalSince(indexed) > 5 { index() }
        if let u = cache[want] { return u }
        guard want.count > 2 else { return nil }
        let close = cache.keys.filter { $0.hasPrefix(want) || $0.hasSuffix(" " + want) }
        return close.min { $0.count < $1.count }.flatMap { cache[$0] }
    }

    private static func normal(_ s: String) -> String {
        s.lowercased().replacingOccurrences(of: ".app", with: "").trimmingCharacters(in: .whitespaces)
    }

    private static var indexed = Date.distantPast
    private static func index() {
        indexed = Date()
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
