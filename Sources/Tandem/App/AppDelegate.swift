import AppKit
import Combine
import SwiftUI
import TandemCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    let settings = Settings()
    let voice = Voice()
    let journal = Journal(folder: Journal.standard)
    private(set) lazy var agent = Agent(settings: settings)
    private(set) lazy var panel = PanelController(agent: agent, voice: voice, settings: settings)
    private(set) lazy var chat = ChatWindow(model: ChatModel(settings: settings), voice: voice) { [weak self] in self?.showSettings() }
    private var item: NSStatusItem?
    private var hotKey: HotKey?
    private var hotKeyName = ""
    private var settingsWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        TextReader.warm()
        agent.journal = journal
        panel.openSettings = { [weak self] in self?.showSettings() }
        panel.openChat = { [weak self] in self?.chat.show() }
        joinChat()
        agent.onChat = { [weak self] in self?.chat.show() }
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

    /// How the chat window and the bar work together: one is out of the way while the other is used, and the chat can hand over
    /// anything that needs other apps.
    private func joinChat() {
        chat.onFront = { [weak self] in self?.panel.chat(front: $0) }
        panel.chatTalks = { [weak self] in
            guard let self, self.chat.isFront else { return false }
            self.chat.model.talk(self.voice)
            return true
        }
        let model = chat.model
        model.inFront = { [weak self] in self?.chat.isFront ?? false }
        model.onNews = { if !NSApp.isActive { NSApp.requestUserAttention(.informationalRequest) } }
        unseen = model.$unseen.sink { NSApp.dockTile.badgeLabel = $0.isEmpty ? nil : String($0.count) }
        model.stopMac = { [weak self] in self?.agent.stop() }
        model.onMac = { [weak self] request in
            guard let self else { return "" }
            guard !self.agent.running else { return "It is busy with something else, so this was not started. Ask the user to try again in a moment." }
            // What is wanted is in the app the user was in before the chat, and its window must not be in the way.
            self.agent.observer.target?.activate()
            try? await Task.sleep(for: .milliseconds(250))
            self.panel.comeBack()
            self.agent.submit(request)
            while self.agent.running { try? await Task.sleep(for: .milliseconds(100)) }
            let said = self.agent.message
            return self.agent.isError ? "It did not work: " + said : said.isEmpty ? "Done." : said
        }
    }
    private var unseen: AnyCancellable?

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
        for (title, action, key) in [("Open Tandem", #selector(open), ""), ("Open Chat", #selector(openChat), ""), ("New Conversation", #selector(fresh), ""),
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
        // Shown while the chat window is open. The first one takes the name of the app.
        func add(_ name: String, _ items: [(String, Selector, String)]) {
            let holder = NSMenuItem(), sub = NSMenu(title: name)
            for (title, action, key) in items {
                let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
                if responds(to: action) { i.target = self }
                sub.addItem(i)
            }
            holder.submenu = sub
            main.addItem(holder)
        }
        add("Tandem", [("Settings…", #selector(preferences), ","), ("Hide Tandem", #selector(NSApplication.hide(_:)), "h"), ("Quit Tandem", #selector(quit), "q")])
        add("Chat", [("New Chat", #selector(newChat), "n"), ("Search Chats", #selector(searchChats), "f"), ("Attach Files…", #selector(attachFiles), "u"),
                     ("Previous Chat", #selector(chatAbove), "{"), ("Next Chat", #selector(chatBelow), "}"), ("Export Chat…", #selector(exportChat), "e"), ("Terminal", #selector(toggleTerminal), "j")])
        main.addItem(editItem)
        NSApp.mainMenu = main
    }

    @objc private func open() { panel.show() }
    @objc private func openChat() { chat.show() }
    @objc private func newChat() { chat.model.new() }
    @objc private func searchChats() { chat.model.searchRequest += 1 }
    @objc private func attachFiles() { chat.model.chooseFiles() }
    @objc private func chatAbove() { chat.model.step(-1) }
    @objc private func chatBelow() { chat.model.step(1) }
    @objc private func exportChat() { if let c = chat.model.chat { chat.model.export(c) } }
    @objc private func toggleTerminal() { chat.side.toggle(.terminal) }
    @objc private func quit() { NSApp.terminate(nil) }

    /// These keys belong to the chat window. Pressed in the bar, they must not quit Tandem or start a chat nobody sees.
    func validateMenuItem(_ i: NSMenuItem) -> Bool {
        [#selector(newChat), #selector(quit), #selector(toggleTerminal), #selector(searchChats), #selector(attachFiles), #selector(chatAbove), #selector(chatBelow), #selector(exportChat)].contains(i.action) ? chat.window?.isKeyWindow == true : true
    }

    @objc private func fresh() { agent.newConversation(); panel.show() }
    @objc private func preferences() { showSettings() }

    func showSettings(tab: String = "model") {
        if settingsWindow == nil || tab != "model" {
            settingsWindow?.close()
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(settings: settings, journal: journal, tab: tab)))
            w.title = "Tandem Settings"
            w.styleMask = [.titled, .closable]
            w.titlebarAppearsTransparent = true
            w.backgroundColor = NSColor(Look.surface)
            w.isReleasedWhenClosed = false
            w.center()
            settingsWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if chat.isOpen { chat.show() } else { panel.show() }
        return false
    }
}
