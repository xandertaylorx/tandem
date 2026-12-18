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

    var blocked: Set<String> = Safety.alwaysBlocked { didSet { stream.excluded = blocked; Task { await stream.refreshExclusions() } } }

    init() {
        stream.excluded = blocked
        noteFront(NSWorkspace.shared.frontmostApplication)
        let center = NSWorkspace.shared.notificationCenter
        tokens.append(center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { self?.noteFront(app) }
        })
        tokens.append(center.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { _ = Task { await self?.stream.refreshExclusions() } }
        })
    }

    private func noteFront(_ app: NSRunningApplication?) {
        guard let app, app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        lastApp = app
        chosenDisplay = nil
        ax.prepare(app.processIdentifier)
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
        guard all.indices.contains(n - 1) else { return false }
        chosenDisplay = all[n - 1]
        return true
    }

    /// Opens the feed ahead of time so the first request does not wait for it.
    func warm() async {
        await openFeed(chosenDisplay ?? Displays.holding(nil))
    }

    private var opening: Task<Void, Never>?

    /// macOS can hold capture back behind a permission dialog, so never wait on it for long.
    private func openFeed(_ id: CGDirectDisplayID) async {
        guard ScreenStream.allowed, !stream.running || stream.displayID != id else { return }
        if opening == nil {
            opening = Task { [weak self] in
                try? await self?.stream.start(display: id)
                self?.opening = nil
            }
        }
        let start = CFAbsoluteTimeGetCurrent()
        while opening != nil, CFAbsoluteTimeGetCurrent() - start < 1.5 { try? await Task.sleep(for: .milliseconds(10)) }
    }

    /// Just which app and window is in front, for commands that need nothing else.
    func glance() async -> Observation {
        guard let app = target else { return await observe() }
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
            return Observation(map: ScreenMap(app: app.localizedName ?? "Private app", bundleID: bundle,
                                              window: "hidden: this app is private", display: bounds, size: size,
                                              elements: [], displayCount: count), pid: pid, isPrivate: true)
        }
        await openFeed(id)
        let r = AXReader.allowed ? await ax.read(pid: pid, display: bounds) : AXReader.Result()
        var elements = r.elements, used = false
        // Canvas apps, games and remote desktops say almost nothing through Accessibility.
        let readable = elements.filter { !$0.label.isEmpty }.count
        // Only ever the window in front. Reading the whole display would pick up whatever else is open.
        let area = chosenDisplay == nil ? (r.windowFrame ?? windowFrame) : bounds
        let bare = forceText || readable < 12
        stream.area = area
        if bare, let area, let pixels = stream.frame() {
            used = true
            for t in await TextReader.read(pixels, display: bounds).prefix(250) where area.intersects(t.frame) {
                let c = CGPoint(x: t.frame.midX, y: t.frame.midY)
                let known = elements.contains { $0.frame.contains(c) && $0.frame.height < 80 && $0.label.contains(t.text) }
                if !known { elements.append(ScreenElement(id: ax.id(forText: t.text, at: t.frame), role: "text", label: t.text, frame: t.frame)) }
            }
        }
        return Observation(map: ScreenMap(app: app.localizedName ?? "", bundleID: bundle, window: r.window, display: bounds,
                                          size: size, elements: elements, menus: r.menus, displayCount: count,
                                          truncated: r.truncated),
                           pid: pid, usedRecognition: used, needsEyes: readable < 12, windowFrame: r.windowFrame ?? windowFrame)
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
