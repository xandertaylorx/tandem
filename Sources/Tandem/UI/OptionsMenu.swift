import AppKit
import SwiftUI
import TandemCore

/// The panel's options, as an ordinary Mac menu. It is built once when opened. A SwiftUI menu is rebuilt whenever the
/// panel redraws, which happens many times a second while the microphone is on, so its submenus closed under the pointer.
@MainActor
enum OptionsMenu {
    final class Item: NSMenuItem {
        private let run: () -> Void
        init(_ title: String, on: Bool = false, run: @escaping () -> Void) {
            self.run = run
            super.init(title: title, action: #selector(chosen), keyEquivalent: "")
            target = self
            state = on ? .on : .off
        }
        required init(coder: NSCoder) { fatalError("not used") }
        @objc private func chosen() { run() }
    }

    static func build(controller: PanelController, showsActivity: Binding<Bool>) -> NSMenu {
        let settings = controller.settings, agent = controller.agent
        let menu = NSMenu()
        menu.autoenablesItems = false

        func choices(_ title: String, _ now: String, _ items: [Item]) {
            let parent = NSMenuItem(title: title, action: nil, keyEquivalent: ""), sub = NSMenu()
            sub.autoenablesItems = false
            items.forEach(sub.addItem)
            parent.submenu = sub
            if #available(macOS 14.4, *) { parent.subtitle = now }
            menu.addItem(parent)
        }

        choices("Use", settings.provider.title, uses(settings))
        let models = settings.modelChoices
        if models.count > 1 {
            choices("Model", models.first { $0.id == settings.model }?.title ?? settings.model, models.map { m in
                Item(m.title, on: m.id == settings.model) { settings.model = m.id }
            })
        }
        choices("Action speed", settings.speed.rawValue.capitalized, ActionSpeed.allCases.map { s in
            Item(s.rawValue.capitalized, on: s == settings.speed) { settings.speed = s }
        })
        menu.addItem(.separator())
        menu.addItem(Item("Show me how instead", on: settings.guide) { settings.guide.toggle() })
        menu.addItem(Item("Show activity", on: showsActivity.wrappedValue) { showsActivity.wrappedValue.toggle() })
        menu.addItem(.separator())
        menu.addItem(Item("Open chat window") { controller.openChat() })
        menu.addItem(Item("New conversation", run: agent.newConversation))
        menu.addItem(Item("Clear drawings") { agent.overlay.clear() })
        menu.addItem(.separator())
        menu.addItem(Item("Settings…") { controller.openSettings() })
        menu.addItem(Item("Close Tandem panel", run: controller.hide))
        return menu
    }
}

extension OptionsMenu {
    static func uses(_ settings: Settings) -> [Item] {
        ProviderKind.allCases.map { kind in Item(kind.title, on: kind == settings.provider) { settings.provider = kind } }
    }

    /// Only which model answers, for the chat window.
    static func models(_ settings: Settings, openSettings: @escaping () -> Void) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for m in settings.modelChoices { menu.addItem(Item(m.title, on: m.id == settings.model) { settings.model = m.id }) }
        menu.addItem(.separator())
        let use = NSMenuItem(title: "Use", action: nil, keyEquivalent: ""), sub = NSMenu()
        sub.autoenablesItems = false
        uses(settings).forEach(sub.addItem)
        use.submenu = sub
        menu.addItem(use)
        menu.addItem(Item("Model settings…", run: openSettings))
        return menu
    }
}

/// Where the button is on the screen, so the menu opens under it.
struct ScreenAnchor: NSViewRepresentable {
    final class Holder { weak var view: NSView? }
    let holder: Holder
    func makeNSView(context: Context) -> NSView { let v = NSView(); holder.view = v; return v }
    func updateNSView(_ view: NSView, context: Context) { holder.view = view }
}
