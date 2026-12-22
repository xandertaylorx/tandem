import AppKit
import TandemCore

struct Observation: Sendable {
    var map: ScreenMap
    var pid: pid_t
    /// The app is on the private list: nothing was read and nothing may be done to it.
    var isPrivate = false
    var usedRecognition = false
    /// The app says too little about itself to be used without seeing it.
    var needsEyes = false
    /// When the picture the model is answering about was taken.
    var seen: CFAbsoluteTime?
    var windowFrame: CGRect?
}

/// Combines the live feed, the accessibility tree and text recognition into one screen map.
@MainActor
final class Observer {
    let stream = ScreenStream()
    let ax = AXReader()
    private var lastApp: NSRunningApplication?
    private var chosenDisplay: CGDirectDisplayID?
    private var tokens: [NSObjectProtocol] = []

    var blocked: Set<String> = Safety.alwaysBlocked { didSet {
        stream.excluded = blocked
        resetFeed()
    } }

    init() {
        stream.excluded = blocked
        noteFront(NSWorkspace.shared.frontmostApplication)
        let center = NSWorkspace.shared.notificationCenter
        tokens.append(center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { self?.noteFront(app) }
        })
        tokens.append(center.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] n in
            let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                if let id = app?.bundleIdentifier, self?.blocked.contains(id) == true { self?.resetFeed() }
            }
        })
    }

    private func noteFront(_ app: NSRunningApplication?) {
        guard let app, app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        stream.scope(to: nil)
        lastApp = app
        chosenDisplay = nil
        if !blocked.contains(app.bundleIdentifier ?? "") { ax.prepare(app.processIdentifier) }
    }

    /// The app the user is working in, ignoring Tandem itself.
    var target: NSRunningApplication? {
        noteIfNew(NSWorkspace.shared.frontmostApplication)
        return lastApp
    }

    private func noteIfNew(_ app: NSRunningApplication?) {
        if let app, app.processIdentifier != lastApp?.processIdentifier { noteFront(app) }
    }

    func choose(display n: Int) -> Bool {
        let all = Displays.all()
        guard n > 0, all.indices.contains(n - 1) else { return false }
        chosenDisplay = all[n - 1]
        return true
    }

    func endRequest() {
        chosenDisplay = nil
        stream.recording = false
        stream.scope(to: nil)
    }

    /// Read locally only after a repaint or a periodic fallback for very small text changes.
    /// The caller decides whether to notify the person or give the model another turn.
    func waitForText(_ phrase: String, timeout: Double, pid: pid_t) async -> (Observation, ScreenElement)? {
        let end = ProcessInfo.processInfo.systemUptime + timeout
        func folded(_ s: String) -> String {
            s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
                .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        let needle = folded(phrase)
        guard !needle.isEmpty else { return nil }
        while !Task.isCancelled, target?.processIdentifier == pid, ProcessInfo.processInfo.systemUptime < end {
            let version = stream.changeCount
            let now = await observe(forceText: true)
            guard !Task.isCancelled, !now.isPrivate, now.pid == pid, target?.processIdentifier == pid else { break }
            let matches = now.map.elements.filter {
                $0.role != "password" && (folded($0.label).contains(needle) || folded($0.value).contains(needle))
            }
            if let hit = matches.min(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }) {
                return (now, hit)
            }
            try? await Task.sleep(for: .milliseconds(350))
            if version == stream.changeCount {
                _ = await stream.waitForChange(limit: min(2, max(0, end - ProcessInfo.processInfo.systemUptime)))
            }
        }
        return nil
    }

    /// Opens the feed ahead of time so the first request does not wait for it.
    func warm() async {
        await openFeed(chosenDisplay ?? Displays.holding(nil))
    }

    private var opening: Task<Void, Never>?

    /// Serialise filter changes with display changes. No frames are eligible until the new feed opens.
    func resetFeed() {
        stream.scope(to: nil)
        chosenDisplay = nil
        let previous = opening
        previous?.cancel()
        opening = Task {
            await previous?.value
            await stream.stop()
            if !Task.isCancelled { opening = nil }
        }
    }

    /// macOS can hold capture back behind a permission dialog, so never wait on it for long.
    private func openFeed(_ id: CGDirectDisplayID) async {
        guard ScreenStream.allowed, !Task.isCancelled else { return }
        let start = CFAbsoluteTimeGetCurrent()
        while opening != nil, CFAbsoluteTimeGetCurrent() - start < 1.5, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(10)) }
        guard !Task.isCancelled, !stream.running || stream.displayID != id else { return }
        if opening == nil {
            opening = Task { [weak self] in
                try? await self?.stream.start(display: id)
                if !Task.isCancelled { self?.opening = nil }
            }
        }
        while opening != nil, CFAbsoluteTimeGetCurrent() - start < 1.5, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(10)) }
    }

    /// Just which app and window is in front, for commands that need nothing else.
    func glance() async -> Observation {
        guard let app = target else { return await observe() }
        if blocked.contains(app.bundleIdentifier ?? "") { return await observe() }
        let pid = app.processIdentifier, frame = Displays.frontWindow(pid)
        let bounds = CGDisplayBounds(Displays.holding(frame)), bundle = app.bundleIdentifier ?? ""
        let title = await ax.perform {
            let a = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(a, 0.2)
            return a.child(kAXFocusedWindowAttribute)?.text(kAXTitleAttribute) ?? ""
        }
        return Observation(map: ScreenMap(app: app.localizedName ?? "", bundleID: bundle, window: title, display: bounds,
                                          size: Self.modelSize(bounds), elements: []),
                           pid: pid, isPrivate: blocked.contains(bundle), windowFrame: frame)
    }

    func observe(forceText: Bool = false) async -> Observation {
        guard let app = target else {
            let d = Displays.holding(nil), b = CGDisplayBounds(d)
            return Observation(map: ScreenMap(app: "none", window: "", display: b, size: Self.modelSize(b), elements: []), pid: 0)
        }
        let bundle = app.bundleIdentifier ?? "", pid = app.processIdentifier
        let windowFrame = Displays.frontWindow(pid)
        let id = chosenDisplay ?? Displays.holding(windowFrame)
        let bounds = CGDisplayBounds(id), size = Self.modelSize(bounds)
        let count = Displays.all().count
        if blocked.contains(bundle) {
            stream.scope(to: nil)
            return Observation(map: ScreenMap(app: app.localizedName ?? "Private app", bundleID: bundle,
                                              window: "hidden: this app is private", display: bounds, size: size,
                                              elements: [], displayCount: count), pid: pid, isPrivate: true)
        }
        await openFeed(id)
        let r = AXReader.allowed && !Task.isCancelled ? await ax.read(pid: pid, display: bounds) : AXReader.Result()
        var elements = r.elements, used = false
        // Canvas apps, games and remote desktops say almost nothing through Accessibility.
        let readable = elements.filter { !$0.label.isEmpty }.count
        // Only ever the window in front. Reading the whole display would pick up whatever else is open.
        let ready = opening == nil && stream.displayID == id && !Task.isCancelled && target?.processIdentifier == pid
        let area = !ready ? nil : (chosenDisplay == nil ? (r.windowFrame ?? windowFrame) : bounds)
        let bare = forceText || readable < 12
        let secure = elements.filter { $0.role == "password" }.map { $0.frame.insetBy(dx: -4, dy: -4) }
        stream.scope(to: area, hiding: secure)
        if bare, let area = area?.intersection(bounds), !area.isEmpty, let pixels = stream.frame() {
            used = true
            for t in await TextReader.read(pixels, display: bounds, area: area).prefix(250)
                where area.contains(t.frame) && !secure.contains(where: { $0.intersects(t.frame) }) {
                let c = CGPoint(x: t.frame.midX, y: t.frame.midY)
                let known = elements.contains { $0.frame.contains(c) && $0.frame.height < 80 && $0.label.contains(t.text) }
                if !known { elements.append(ScreenElement(id: ax.id(forText: t.text, at: t.frame), role: "text", label: t.text, frame: t.frame)) }
            }
        }
        var map = ScreenMap(app: app.localizedName ?? "", bundleID: bundle, window: r.window, display: bounds,
                                          size: size, elements: elements, menus: r.menus, displayCount: count,
                                          truncated: r.truncated)
        map.selection = r.selection
        map.others = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && $0.processIdentifier != pid && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier
                && !blocked.contains($0.bundleIdentifier ?? "")
        }.compactMap(\.localizedName).sorted()
        return Observation(map: map, pid: pid, usedRecognition: used, needsEyes: readable < 12, windowFrame: r.windowFrame ?? windowFrame)
    }

    nonisolated static func modelSize(_ b: CGRect) -> CGSize {
        let scale = min(1, 1280 / max(b.width, b.height))
        return CGSize(width: (b.width * scale).rounded(), height: (b.height * scale).rounded())
    }
}

enum Displays {
    static func all() -> [CGDirectDisplayID] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16), n: UInt32 = 0
        CGGetActiveDisplayList(16, &ids, &n)
        return Array(ids.prefix(Int(n)))
    }

    /// The display showing most of a window, or the one under the pointer.
    static func holding(_ frame: CGRect?) -> CGDirectDisplayID {
        let ids = all()
        if let frame {
            func area(_ d: CGDirectDisplayID) -> CGFloat { let r = CGDisplayBounds(d).intersection(frame); return r.isNull ? 0 : r.width * r.height }
            if let best = ids.max(by: { area($0) < area($1) }), area(best) > 0 { return best }
        }
        let p = CGEvent(source: nil)?.location ?? .zero
        return ids.first { CGDisplayBounds($0).contains(p) } ?? CGMainDisplayID()
    }

    static func frontWindow(_ pid: pid_t) -> CGRect? {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        return list?.lazy.filter { $0[kCGWindowOwnerPID as String] as? pid_t == pid && $0[kCGWindowLayer as String] as? Int == 0 }
            .compactMap { ($0[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) } }
            .first { $0.width > 80 && $0.height > 60 }
    }

    /// Converts between the top-left origin of events and Accessibility and AppKit's bottom-left origin.
    static func flip(_ r: CGRect) -> CGRect {
        let h = NSScreen.screens.first?.frame.height ?? 0
        return CGRect(x: r.minX, y: h - r.maxY, width: r.width, height: r.height)
    }
}
