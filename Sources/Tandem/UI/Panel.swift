import AppKit
import SwiftUI
import TandemCore

/// Floats above everything without taking the focus away from the app being used.
final class Panel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class PanelController: NSObject, NSWindowDelegate, ObservableObject {
    @Published var draft = ""
    @Published var focusRequest = 0
    let agent: Agent
    let voice: Voice
    let settings: Settings
    var openSettings: () -> Void = {}
    private let panel: Panel
    private var snapping = false
    private var dragEnd: Task<Void, Never>?
    private static let width: CGFloat = 480

    init(agent: Agent, voice: Voice, settings: Settings) {
        self.agent = agent
        self.voice = voice
        self.settings = settings
        panel = Panel(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 80),
                      styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: false)
        super.init()
        panel.level = .statusBar
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.delegate = self
        panel.title = "Tandem"
        let host = NSHostingView(rootView: PanelView(controller: self, agent: agent, voice: voice, settings: settings))
        host.sizingOptions = []
        panel.contentView = host
        agent.releaseKeyboard = { [weak self] in self?.releaseKeyboard() ?? true }
        agent.speak = { [weak self] text in if self?.settings.speak == true { self?.voice.say(text) } }
        voice.onUtterance = { [weak self] text in self?.agent.submit(text) }
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            MainActor.assumeIsolated { self?.handle(e) ?? false } ? nil : e
        }
    }

    private func handle(_ e: NSEvent) -> Bool {
        guard panel.isKeyWindow else { return false }
        if e.modifierFlags.contains(.command), e.charactersIgnoringModifiers == "d" { voice.toggle(); return true }
        if e.keyCode == 53 {
            if !draft.isEmpty { draft = "" } else if !agent.running { hide() }
            return true
        }
        return false
    }

    var visible: Bool { panel.isVisible }

    func toggle() { if panel.isVisible, panel.isKeyWindow || !agent.running { hide() } else { show() } }

    func show() {
        if !panel.isVisible { place(on: NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main) }
        panel.makeKeyAndOrderFront(nil)
        focusRequest += 1
        agent.warm()
    }

    func hide() {
        voice.stop()
        voice.hush()
        panel.orderOut(nil)
    }

    func send() {
        let text = draft
        draft = ""
        agent.submit(text)
        if agent.running { _ = releaseKeyboard() }
    }

    /// Keystrokes go to whichever window is key, so the panel has to let go before Tandem types.
    private func releaseKeyboard() -> Bool {
        guard panel.isKeyWindow else { return true }
        guard draft.isEmpty else { return false }
        panel.orderOut(nil)
        panel.orderFrontRegardless()
        return !panel.isKeyWindow
    }

    // MARK: Position

    func resize(_ height: CGFloat) {
        guard abs(panel.frame.height - height) > 0.5 else { return }
        var f = panel.frame
        f.origin.y += f.height - height
        f.size = CGSize(width: Self.width, height: height)
        panel.setFrame(f, display: true)
    }

    private func place(on screen: NSScreen?, animate: Bool = false) {
        guard let area = screen?.visibleFrame else { return }
        let f = panel.frame
        let x = settings.corner == "left" ? area.minX + 8 : settings.corner == "right" ? area.maxX - Self.width - 8 : area.midX - Self.width / 2
        snapping = true
        let target = NSRect(x: x, y: area.maxY - f.height - 4, width: Self.width, height: f.height)
        panel.setFrame(target, display: true, animate: animate && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        snapping = false
    }

    /// After a drag, settle into the nearest of left, centre or right.
    func windowDidMove(_ notification: Notification) {
        guard !snapping, NSEvent.pressedMouseButtons & 1 == 1 else { return }
        dragEnd?.cancel()
        dragEnd = Task {
            while NSEvent.pressedMouseButtons & 1 == 1 { try? await Task.sleep(for: .milliseconds(50)); if Task.isCancelled { return } }
            guard let screen = NSScreen.screens.first(where: { $0.frame.contains(CGPoint(x: panel.frame.midX, y: panel.frame.midY)) })
                ?? panel.screen else { return }
            let t = (panel.frame.midX - screen.frame.minX) / screen.frame.width
            settings.corner = t < 0.36 ? "left" : t > 0.64 ? "right" : "center"
            place(on: screen, animate: true)
        }
    }
}

struct PanelView: View {
    @ObservedObject var controller: PanelController
    @ObservedObject var agent: Agent
    @ObservedObject var voice: Voice
    @ObservedObject var settings: Settings
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            bar
            if !lines.isEmpty { detail }
        }
        .background(Color(white: 0.09).opacity(0.96), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.white.opacity(0.14)))
        .shadow(color: .black.opacity(0.35), radius: 12, y: 5)
        .padding(16)
        .environment(\.colorScheme, .dark)
        .fixedSize(horizontal: false, vertical: true)
        .background(GeometryReader { g in
            Color.clear.onAppear { controller.resize(g.size.height) }.onChange(of: g.size.height) { _, h in controller.resize(h) }
        })
        .frame(maxHeight: .infinity, alignment: .top)
        .onChange(of: controller.focusRequest) { focused = true }
        .task(id: settings.provider) { try? await settings.loadCatalog() }
    }

    private var bar: some View {
        HStack(spacing: 10) {
            StatusDot(phase: agent.phase, listening: voice.listening, level: voice.level)
            TextField("", text: $controller.draft)
                .textFieldStyle(.plain).font(.system(size: 16)).focused($focused).onSubmit(controller.send)
                .background(alignment: .leading) {
                    // The system placeholder is too faint on a dark panel.
                    if controller.draft.isEmpty {
                        Text(prompt).font(.system(size: 16)).foregroundStyle(.white.opacity(0.62)).lineLimit(1).truncationMode(.head)
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                .accessibilityLabel("Request")
            if agent.running {
                Button(action: agent.stop) { Label("Stop", systemImage: "stop.fill").font(.system(size: 13, weight: .semibold)) }
                    .buttonStyle(PillButton(fill: Color(red: 0.85, green: 0.22, blue: 0.2), text: .white)).help("Stop (Esc twice)")
            }
            Button { voice.toggle() } label: { Image(systemName: voice.listening ? "mic.fill" : "mic") }
                .buttonStyle(IconButton(on: voice.listening)).help("Talk (⌘D)")
                .accessibilityLabel(voice.listening ? "Stop listening" : "Talk")
            Menu {
                Picker("Use", selection: $settings.provider) { ForEach(ProviderKind.allCases) { Text($0.title).tag($0) } }
                    .pickerStyle(.inline)
                if !(settings.catalog[settings.provider.rawValue] ?? []).isEmpty { ModelPicker(settings: settings).pickerStyle(.menu) }
                Toggle("Show me how instead of doing it", isOn: $settings.guide)
                Divider()
                Button("New conversation", action: agent.newConversation)
                Button("Clear drawings") { agent.overlay.clear() }
                Button("Settings…", action: controller.openSettings)
            } label: { Image(systemName: "ellipsis") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 26).accessibilityLabel("More")
        }
        .padding(.horizontal, 14).frame(height: 48)
    }

    private var prompt: String {
        if voice.listening { return voice.partial.isEmpty ? "Listening…" : voice.partial }
        if agent.running { return "Add to this, or change it" }
        return settings.guide ? "What should I show you?" : "What should I do?"
    }

    private enum Line { case problem, approval, message, log }
    private var lines: [Line] {
        var l: [Line] = []
        if voice.problem != nil { l.append(.problem) }
        if agent.approval != nil { l.append(.approval) }
        if !agent.message.isEmpty { l.append(.message) }
        if !agent.log.isEmpty || agent.running || agent.timing != nil { l.append(.log) }
        return l
    }

    private var detail: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider().overlay(.white.opacity(0.1))
            if let p = voice.problem { Text(p).font(.system(size: 13)).foregroundStyle(Color(red: 1, green: 0.6, blue: 0.55)) }
            if let a = agent.approval {
                VStack(alignment: .leading, spacing: 10) {
                    Text(a).font(.system(size: 15, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Go ahead") { agent.decide(true) }.buttonStyle(PillButton(fill: Palette.accent, text: .black))
                        Button("Don’t") { agent.decide(false) }.buttonStyle(PillButton(fill: .white.opacity(0.16), text: .white))
                    }
                }
            }
            if !agent.message.isEmpty {
                ScrollView {
                    Text(agent.message).font(.system(size: 15)).textSelection(.enabled)
                        .foregroundStyle(agent.isError ? Color(red: 1, green: 0.6, blue: 0.55) : .white)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 180).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(agent.log.suffix(3)) { e in
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Image(systemName: e.failed ? "exclamationmark.triangle.fill" : "checkmark").font(.system(size: 10, weight: .bold))
                        .foregroundStyle(e.failed ? Palette.accent : .white.opacity(0.6))
                    Text(e.text).font(.system(size: 13)).lineLimit(1).foregroundStyle(.white.opacity(0.8))
                }
                .accessibilityElement(children: .combine)
            }
            status
        }
        .padding(.horizontal, 16).padding(.bottom, 13)
    }

    private var status: some View {
        HStack {
            Text(phaseText)
            Spacer()
            if let t = agent.timing, t.firstAction > 0 {
                Text("first action \(t.firstAction) ms" + (t.total > 0 ? " · done in \(String(format: "%.1f", Double(t.total) / 1000)) s" : ""))
                    .monospacedDigit()
            }
        }
        .font(.system(size: 12)).foregroundStyle(.white.opacity(0.62))
    }

    private var phaseText: String {
        switch agent.phase {
        case .idle:
            let model = settings.model.isEmpty ? settings.defaultModelName : settings.model
            return settings.provider.title + (model.isEmpty ? "" : " · " + model)
        case .thinking: return "Thinking"
        case .acting: return "Working. Move the mouse to take over."
        case .paused: return "Paused while you use the Mac"
        case .approval: return "Waiting for you"
        case .watching: return "Watching the screen"
        }
    }
}

struct StatusDot: View {
    let phase: Agent.Phase
    let listening: Bool
    let level: Float
    private var color: Color {
        switch phase {
        case .idle: return listening ? Color(red: 1, green: 0.35, blue: 0.3) : .white.opacity(0.45)
        case .paused: return .white.opacity(0.7)
        default: return Palette.accent
        }
    }
    var body: some View {
        Circle().fill(color).frame(width: 10, height: 10)
            .overlay(Circle().stroke(color.opacity(0.5), lineWidth: 2).scaleEffect(listening ? 1.2 + CGFloat(level) : 1))
            .frame(width: 22, height: 22).animation(.easeOut(duration: 0.1), value: level).accessibilityHidden(true)
    }
}

struct PillButton: ButtonStyle {
    let fill: Color, text: Color
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13, weight: .semibold)).foregroundStyle(text).padding(.horizontal, 13).frame(height: 28)
            .background(fill.opacity(configuration.isPressed ? 0.7 : 1), in: Capsule()).contentShape(Capsule())
    }
}

struct IconButton: ButtonStyle {
    let on: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 15)).foregroundStyle(on ? Color(red: 1, green: 0.4, blue: 0.35) : .white.opacity(0.85))
            .frame(width: 28, height: 28).background(.white.opacity(configuration.isPressed ? 0.18 : 0), in: Circle()).contentShape(Circle())
    }
}
