import AppKit
import SwiftUI
import TandemCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let settings = Settings()
    let voice = Voice()
    let journal = Journal(folder: Journal.standard)
    private(set) lazy var agent = Agent(settings: settings)
    private(set) lazy var panel = PanelController(agent: agent, voice: voice, settings: settings)
    private var item: NSStatusItem?
    private var hotKey: HotKey?
    private var hotKeyName = ""
    private var settingsWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        TextReader.warm()
        agent.journal = journal
        panel.openSettings = { [weak self] in self?.showSettings() }
        settings.onChange = { [weak self] in
            // Published values change just after this runs.
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.settingsChanged() } }
        }
        settingsChanged()
        buildMenus()
        if !settings.introduced || !AXReader.allowed || !ScreenStream.allowed {
            settings.introduced = true
            showSettings(tab: "permissions")
        }
        Speakers.recover()
        panel.show()
        greet()
    }

    /// Once only, and gone at the first click or key.
    private func greet() {
        guard !UserDefaults.standard.bool(forKey: "greeted"), let screen = NSScreen.main else { return }
        UserDefaults.standard.set(true, forKey: "greeted")
        let f = Displays.flip(screen.frame), overlay = agent.overlay
        guard let id = overlay.play(.hello(CGPoint(x: f.midX, y: f.minY + f.height * 0.42))) else { return }
        var monitors: [Any] = []
        func skip() {
            overlay.model.splashes.removeAll { $0.id == id }
            monitors.forEach(NSEvent.removeMonitor)
            monitors = []
        }
        let any: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .keyDown]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: any, handler: { _ in MainActor.assumeIsolated { skip() } }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: any, handler: { e in MainActor.assumeIsolated { skip() }; return e }) { monitors.append(m) }
        Task { try? await Task.sleep(for: .seconds(Hello.life + 0.1)); skip() }
    }

    private func settingsChanged() {
        agent.applySettings()
        if hotKeyName != settings.shortcut {
            hotKeyName = settings.shortcut
            hotKey = nil
            hotKey = HotKey(Shortcut.all.first { $0.id == hotKeyName } ?? Shortcut.all[0]) { [weak self] in
                MainActor.assumeIsolated { self?.panel.toggle() }
            }
        }
    }

    private func buildMenus() {
        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.button?.image = TandemMark.menuBar
        let menu = NSMenu()
        for (title, action, key) in [("Open Tandem", #selector(open), ""), ("New Conversation", #selector(fresh), ""),
                                     ("Settings…", #selector(preferences), ","), ("-", nil, ""),
                                     ("Quit Tandem", #selector(NSApplication.terminate(_:)), "q")] as [(String, Selector?, String)] {
            if title == "-" { menu.addItem(.separator()); continue }
            let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
            if title != "Quit Tandem" { i.target = self }
            menu.addItem(i)
        }
        status.menu = menu
        item = status

        // Without an Edit menu, copy and paste do not work in text fields.
        let main = NSMenu(), editItem = NSMenuItem(), edit = NSMenu(title: "Edit")
        for (title, action, key) in [("Undo", "undo:", "z"), ("Cut", "cut:", "x"), ("Copy", "copy:", "c"),
                                     ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a"), ("Close", "performClose:", "w")] {
            edit.addItem(NSMenuItem(title: title, action: Selector((action)), keyEquivalent: key))
        }
        editItem.submenu = edit
        main.addItem(NSMenuItem())
        main.addItem(editItem)
        NSApp.mainMenu = main
    }

    @objc private func open() { panel.show() }
    @objc private func fresh() { agent.newConversation(); panel.show() }
    @objc private func preferences() { showSettings() }

    func showSettings(tab: String = "model") {
        if settingsWindow == nil || tab != "model" {
            settingsWindow?.close()
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(settings: settings, journal: journal, tab: tab)))
            w.title = "Tandem Settings"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            settingsWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool { panel.show(); return true }
}
