import AppKit
import Combine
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
    /// While talking, the panel is only a small bubble.
    @Published private(set) var compact = false
    /// Out of the way: only a small handle at the top of the screen, until the pointer reaches it.
    @Published private(set) var tucked = false
    private var resting: Task<Void, Never>?
    private var hovering = false
    /// Brought up by the talk key, so it leaves again afterwards.
    private var summoned = false
    private var spoke = false
    private var settling: Task<Void, Never>?
    private var watching: Set<AnyCancellable> = []
    let agent: Agent
    let voice: Voice
    let settings: Settings
    var openSettings: () -> Void = {}
    private let panel: Panel
    private var snapping = false
    private var talkStarted: Date?
    private var dragEnd: Task<Void, Never>?
    private static let width: CGFloat = 420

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
        agent.overlay.panelFrame = { [weak self] in
            guard let self, self.panel.isVisible else { return nil }
            // Without the margin left for its shadow.
            var f = self.panel.frame.insetBy(dx: 20, dy: 20)
            if self.tucked {
                let all = self.panel.frame, w = PanelView.handleWidth
                f = CGRect(x: self.settings.corner == "left" ? all.minX : self.settings.corner == "right" ? all.maxX - w : all.midX - w / 2,
                           y: all.minY, width: w, height: all.height)
            } else if self.compact {
                let w = PanelView.bubbleWidth
                f.origin.x = self.settings.corner == "left" ? f.minX : self.settings.corner == "right" ? f.maxX - w : f.midX - w / 2
                f.size.width = w
            }
            return Displays.flip(f)
        }
        agent.releaseKeyboard = { [weak self] in self?.releaseKeyboard() ?? true }
        agent.speak = { [weak self] text in if self?.settings.speak == true { self?.voice.say(text) } }
        agent.onHide = { [weak self] in self?.hide() }
        agent.onStop = { [weak voice] in voice?.stop(); voice?.hush() }
        voice.onUtterance = { [weak self] heard in self?.spoke = true; self?.agent.submit(heard) }
        voice.names = { [weak agent] in await agent?.names() ?? [] }
        // Published values change just after these run.
        voice.$listening.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] _ in MainActor.assumeIsolated { self?.settle() } }.store(in: &watching)
        agent.$phase.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] _ in MainActor.assumeIsolated { self?.settle() } }.store(in: &watching)
        // Clicking into another app means the panel is done with.
        NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
            MainActor.assumeIsolated { self?.rest(after: 0.6) }
        }
        voice.onCorrection = { [weak self] in
            guard let self, self.agent.approval == nil else { return }
            self.agent.pause()
        }
        // Hold ⌘D to talk and let go to send; tap it to keep listening.
        NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyUp]) { [weak self] e in
            MainActor.assumeIsolated { self?.endTalk(e); if e.type == .flagsChanged { self?.talkAnywhere(e) } }
            return e
        }
        NSEvent.addGlobalMonitorForEvents(matching: [.flagsChanged, .keyUp, .keyDown]) { [weak self] e in
            MainActor.assumeIsolated { self?.endTalk(e); self?.talkAnywhere(e) }
        }
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            MainActor.assumeIsolated { self?.handle(e) ?? false } ? nil : e
        }
    }

    /// A bubble while listening or carrying out something that was said, then back to how it was.
    private func settle() {
        settling?.cancel()
        // The panel stays as it is under an open menu.
        guard !menuOpen else { return }
        rest(after: 5)
        if voice.listening || (agent.running && spoke) {
            tucked = false
            if draft.isEmpty {
                if !compact { agent.dismiss() }
                compact = true
            }
            return
        }
        guard compact else { return }
        settling = Task {
            // The words may still be on their way to becoming a request.
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            if summoned, voice.problem == nil, !agent.inPanel {
                summoned = false
                panel.orderOut(nil)
                if agent.overlay.model.marks.isEmpty { agent.observer.resetFeed() }
            }
            compact = false
            rest(after: 1)
        }
    }

    private var idle: Bool {
        settings.tucks && panel.isVisible && !compact && !menuOpen && !hovering && draft.isEmpty && !agent.running
            && !voice.listening && agent.approval == nil && !agent.inPanel && voice.problem == nil
    }

    /// Tucks the panel away after a while, if nothing is happening in it by then.
    private func rest(after seconds: Double) {
        resting?.cancel()
        guard settings.tucks, !tucked else { return }
        resting = Task {
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, idle else { return }
            _ = releaseKeyboard()
            tucked = true
        }
    }

    /// Reaching for the handle brings the panel back; leaving it again puts it away.
    func hover(_ inside: Bool) {
        hovering = inside
        resting?.cancel()
        guard inside else { rest(after: panel.isKeyWindow ? 6 : 1.2); return }
        guard tucked else { return }
        // Only a pointer that stays, not one on its way to a tab or the menu bar.
        resting = Task {
            try? await Task.sleep(for: .milliseconds(250))
            if !Task.isCancelled, hovering { tucked = false }
        }
    }

    /// Back to the full panel, from a click on the bubble.
    func expand() {
        voice.stop()
        spoke = false
        show()
    }

    /// Hold the talk key on its own in any app to talk. This works while Tandem is busy too, when its panel has given
    /// the keyboard back. Pressing any other key means it was an ordinary shortcut.
    private var talkHold: Task<Void, Never>?
    private var talkingAnywhere = false
    private func talkAnywhere(_ e: NSEvent) {
        let held = e.type == .flagsChanged && settings.talkKey.pressed(code: e.keyCode, flags: CGEventFlags(rawValue: UInt64(e.modifierFlags.rawValue)))
        if held {
            talkHold?.cancel()
            talkHold = Task {
                try? await Task.sleep(for: .milliseconds(160))
                guard !Task.isCancelled, !voice.listening else { return }
                talkingAnywhere = true
                if !panel.isVisible {
                    summoned = true
                    tucked = false
                    compact = true
                    place(on: NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main)
                    panel.orderFrontRegardless()
                    agent.warm()
                }
                await voice.start(pushToTalk: true)
            }
        } else if e.type != .keyUp {
            talkHold?.cancel()
            guard talkingAnywhere else { return }
            talkingAnywhere = false
            if e.type == .keyDown { voice.stop() } else { voice.release() }
        }
    }

    private func endTalk(_ event: NSEvent) {
        guard let start = talkStarted,
              (event.type == .keyUp ? event.keyCode == 2 : !event.modifierFlags.contains(.command)) else { return }
        talkStarted = nil
        if Date().timeIntervalSince(start) > 0.5 { voice.release() } else {
            voice.keepListening()
            // Listening from here on, so the keyboard goes back to the app being used.
            _ = releaseKeyboard()
        }
    }

    private func handle(_ e: NSEvent) -> Bool {
        guard panel.isKeyWindow else { return false }
        if e.modifierFlags.contains(.command), e.charactersIgnoringModifiers == "d" {
            guard !e.isARepeat else { return true }
            talkStarted = Date()
            if voice.listening { voice.stop(); talkStarted = nil } else { Task { await voice.start(pushToTalk: true) } }
            return true
        }
        if e.keyCode == 53 {
            if !draft.isEmpty { draft = "" } else if !agent.running { hide() }
            return true
        }
        return false
    }

    private var menuOpen = false
    func openMenu(under view: NSView?, showsActivity: Binding<Bool>) {
        guard !menuOpen else { return }
        var at = NSEvent.mouseLocation
        if let view, let window = view.window {
            let r = window.convertToScreen(view.convert(view.bounds, to: nil))
            at = NSPoint(x: r.minX, y: r.minY - 6)
        }
        menuOpen = true
        // Returns once something is chosen or the menu is dismissed.
        OptionsMenu.build(controller: self, showsActivity: showsActivity).popUp(positioning: nil, at: at, in: nil)
        menuOpen = false
        settle()
        rest(after: 5)
    }

    var visible: Bool { panel.isVisible }
    /// Development only, for pictures.
    func preview(compact on: Bool, tucked away: Bool = false) { watching = []; settling?.cancel(); resting?.cancel(); compact = on; tucked = away }
    var view: NSView? { panel.contentView }

    func toggle() { if panel.isVisible, !tucked, panel.isKeyWindow || !agent.running { hide() } else { show() } }

    func show() {
        if !panel.isVisible { place(on: NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main) }
        panel.makeKeyAndOrderFront(nil)
        summoned = false
        settling?.cancel()
        compact = false
        tucked = false
        rest(after: 10)
        focusRequest += 1
        agent.warm()
        Task { await voice.warm() }
    }

    func hide() {
        talkStarted = nil
        summoned = false
        spoke = false
        agent.stop()
        agent.overlay.hush()
        agent.observer.resetFeed()
        voice.stop()
        voice.hush()
        panel.orderOut(nil)
    }

    func send() {
        let text = draft
        draft = ""
        spoke = false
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

/// Paper in light mode, ink in dark mode, and one colour that always means Tandem.
enum Look {
    private static func pair(_ light: NSColor, _ dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light })
    }
    static let surface = pair(NSColor(red: 0.992, green: 0.988, blue: 0.988, alpha: 1), NSColor(red: 0.098, green: 0.094, blue: 0.09, alpha: 1))
    static let text = pair(NSColor(white: 0.06, alpha: 1), NSColor(white: 0.96, alpha: 1))
    static let quiet = pair(NSColor(white: 0.4, alpha: 1), NSColor(white: 0.66, alpha: 1))
    static let line = pair(NSColor(white: 0, alpha: 0.09), NSColor(white: 1, alpha: 0.13))
    static let wash = pair(NSColor(white: 0, alpha: 0.06), NSColor(white: 1, alpha: 0.1))
    static let problem = pair(NSColor(red: 0.74, green: 0.14, blue: 0.1, alpha: 1), NSColor(red: 1, green: 0.6, blue: 0.55, alpha: 1))
    static let cursor = pair(NSColor(red: 0.95, green: 0.6, blue: 0.05, alpha: 1), NSColor(red: 1, green: 0.76, blue: 0.2, alpha: 1))
}

/// One line. Replies appear on the screen itself, so it only grows for a decision, a problem or a long answer.
struct PanelView: View {
    @ObservedObject var controller: PanelController
    @ObservedObject var agent: Agent
    @ObservedObject var voice: Voice
    @ObservedObject var settings: Settings
    @FocusState private var focused: Bool
    @State private var showsActivity = false
    @State private var menuAnchor = ScreenAnchor.Holder()

    static let bubbleWidth: CGFloat = 76
    static let handleWidth: CGFloat = 44
    @Environment(\.accessibilityReduceMotion) private var still

    /// Anything to read or decide needs the full panel.
    private var away: Bool { controller.tucked && voice.problem == nil && agent.approval == nil && !agent.inPanel }
    private var small: Bool { controller.compact && voice.problem == nil && agent.approval == nil && !agent.inPanel }
    private var side: Alignment { settings.corner == "left" ? .topLeading : settings.corner == "right" ? .topTrailing : .top }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if away { handle } else if small { bubble } else { full.frame(width: 380).transition(.opacity) }
        }
        .background(shape.fill(Look.surface).shadow(color: .black.opacity(small || away ? 0.2 : 0.14), radius: away ? 2 : small ? 9 : 14, y: away ? 1 : small ? 3 : 5))
        .overlay(shape.strokeBorder(Look.line))
        .clipShape(shape.inset(by: -20))
        .animation(still ? nil : .spring(duration: 0.32, bounce: 0.15), value: small)
        .animation(still ? nil : .spring(duration: 0.3, bounce: 0.1), value: away)
        .padding(.horizontal, away ? 3 : 20).padding(.bottom, away ? 6 : 20).padding(.top, away ? 2 : 20)
        // The margin counts too, or the panel would open out from under the pointer and close again.
        .contentShape(Rectangle()).onHover(perform: controller.hover)
        .fixedSize(horizontal: false, vertical: true)
        .background(GeometryReader { g in
            Color.clear.onAppear { controller.resize(g.size.height) }.onChange(of: g.size.height) { _, h in controller.resize(h) }
        })
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: side)
        .onChange(of: controller.focusRequest) { focused = true }
        .task(id: settings.provider) { try? await settings.loadCatalog() }
    }

    /// All that is left while Tandem is not being used.
    private var handle: some View {
        Button(action: controller.show) {
            Capsule().fill(Look.cursor).frame(width: 26, height: 3).frame(width: Self.handleWidth, height: 9).contentShape(Rectangle())
        }
        .buttonStyle(.plain).transition(.opacity).help("Tandem").accessibilityLabel("Open Tandem")
    }

    /// Only shows that it is listening, or working. Click it for the full panel.
    private var bubble: some View {
        Button(action: controller.expand) {
            HStack(spacing: 7) {
                SecondCursor(phase: agent.phase, listening: false, level: 0)
                VoiceBars(level: voice.listening ? voice.level : 0, on: voice.listening)
            }
            .frame(width: Self.bubbleWidth, height: 36).contentShape(Capsule())
        }
        .buttonStyle(.plain).transition(.opacity)
        .help(voice.listening ? "Listening. Click to stop." : "Working. Click for the panel.")
        .accessibilityLabel(voice.listening ? "Listening. Stop and open the panel" : "Working. Open the panel")
    }

    private var full: some View {
        VStack(alignment: .leading, spacing: 0) {
            bar
            if let p = voice.problem { note(p, Look.problem) }
            if let a = agent.approval { question(a) } else if agent.inPanel { answer }
            if showsActivity { activity }
        }
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 22, style: .circular) }

    private var bar: some View {
        HStack(spacing: 6) {
            SecondCursor(phase: agent.phase, listening: voice.listening, level: voice.level)
            TextField("", text: $controller.draft)
                .textFieldStyle(.plain).font(.system(size: 15)).foregroundStyle(Look.text).focused($focused).onSubmit(controller.send)
                .background(alignment: .leading) {
                    // The empty field doubles as the status line.
                    if controller.draft.isEmpty {
                        Text(prompt).font(.system(size: 15)).foregroundStyle(Look.quiet).lineLimit(1)
                            .truncationMode(voice.listening ? .head : .tail).allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                .accessibilityLabel("Request").accessibilityHint(prompt)
            // While it works, only what you might need in a hurry.
            if !agent.running { more }
            Button { voice.toggle() } label: { Image(systemName: voice.listening ? "mic.fill" : "mic").font(.system(size: 13)) }
                .buttonStyle(RoundButton(solid: voice.listening, bare: true)).help("Talk (⌘D here, or hold \(settings.talkKey.title.prefix(1).lowercased() + settings.talkKey.title.dropFirst()) in any app)")
                .accessibilityLabel(voice.listening ? "Stop listening" : "Talk")
            if agent.running {
                if agent.canPause || agent.phase == .suspended {
                    let paused = agent.phase == .suspended
                    Button {
                        if paused { agent.resume() } else { agent.pause() }
                    } label: {
                        Image(systemName: paused ? "play.fill" : "pause.fill").font(.system(size: 12))
                    }
                    .buttonStyle(RoundButton(solid: false, bare: true)).help(paused ? "Resume" : "Pause")
                    .accessibilityLabel(paused ? "Resume" : "Pause")
                }
                Button(action: agent.stop) { Image(systemName: "stop.fill").font(.system(size: 10)) }
                    .buttonStyle(RoundButton(solid: true)).help("Stop (Esc twice)").accessibilityLabel("Stop")
            }
        }
        .padding(.leading, 12).padding(.trailing, 8).frame(height: 44)
    }

    private var more: some View {
        Button { controller.openMenu(under: menuAnchor.view, showsActivity: $showsActivity) } label: {
            Image(systemName: "ellipsis").font(.system(size: 14)).foregroundStyle(Look.quiet).frame(width: 28, height: 28).contentShape(Circle())
        }
        .buttonStyle(.plain).background(ScreenAnchor(holder: menuAnchor)).help("Options").accessibilityLabel("More")
    }

    private var prompt: String {
        if voice.listening && !voice.partial.isEmpty { return voice.partial }
        if !agent.watchStatus.isEmpty { return agent.watchStatus }
        switch agent.phase {
        case .idle: return !agent.aside.isEmpty && !voice.listening ? agent.aside : voice.listening ? "Listening…" : settings.guide ? "What should I show you?" : "What should I do?"
        case .thinking: return agent.log.last?.text ?? "Thinking…"
        case .acting: return agent.log.last?.text ?? "Working…"
        case .paused: return "Paused while you use the Mac"
        case .suspended: return "Paused"
        case .approval: return "Waiting for you"
        case .watching: return "Your turn. I’m watching."
        }
    }

    private var activity: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            HStack {
                Text("Task activity").fontWeight(.semibold)
                Spacer()
                Text("\(agent.turns) model turns · \(agent.picturesSent) new images")
                    .monospacedDigit().foregroundStyle(Look.quiet)
            }
            if !agent.message.isEmpty, !agent.inPanel { Text(agent.message).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
            if agent.log.isEmpty {
                Text("No app actions yet").foregroundStyle(Look.quiet)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(agent.log.suffix(50).reversed()) { entry in
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Image(systemName: entry.failed ? "exclamationmark.circle" : "arrow.turn.down.right")
                                    .foregroundStyle(entry.failed ? Look.problem : Look.quiet)
                                Text(entry.text).lineLimit(3).textSelection(.enabled)
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(height: min(140, CGFloat(agent.log.count) * 34))
            }
        }
        .font(.system(size: 12)).foregroundStyle(Look.text)
        .padding(.horizontal, 18).padding(.bottom, 16)
    }

    private var answer: some View {
        ScrollView {
            note(agent.message, agent.isError ? Look.problem : Look.text)
        }
        .scrollIndicators(.never).frame(maxHeight: 200).fixedSize(horizontal: false, vertical: true).clipShape(shape)
    }

    private func note(_ text: String, _ color: Color) -> some View {
        Text(text).font(.system(size: 14)).lineSpacing(3).foregroundStyle(color).textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 40).padding(.trailing, 18).padding(.bottom, 16)
    }

    private func question(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollView {
                Text(text).font(.system(size: 14)).lineSpacing(3).foregroundStyle(Look.text)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            }.frame(maxHeight: 180).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                Button("Go ahead") { agent.decide(true) }.buttonStyle(PillButton(solid: true))
                Button("Don’t") { agent.decide(false) }.buttonStyle(PillButton(solid: false))
            }
        }
        .padding(.leading, 40).padding(.trailing, 18).padding(.bottom, 16)
    }
}

/// Tandem's own cursor, sitting in the panel: still when idle, breathing while it works, swelling with your voice.
struct SecondCursor: View {
    let phase: Agent.Phase
    let listening: Bool
    let level: Float
    @Environment(\.accessibilityReduceMotion) private var still
    private var busy: Bool { phase == .thinking || phase == .acting || phase == .watching }
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !busy || still)) { t in
            let wave = busy && !still ? sin(t.date.timeIntervalSinceReferenceDate * 4) : 0
            Image(systemName: "cursorarrow").font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Look.cursor).opacity(phase == .paused ? 0.4 : 0.85 + 0.15 * wave)
                .scaleEffect(listening ? 1 + CGFloat(min(level, 1)) * 0.35 : 1 + 0.07 * wave)
        }
        .frame(width: 22, height: 22).animation(.easeOut(duration: 0.1), value: level).accessibilityHidden(true)
    }
}

/// Five bars that move with your voice, and rest as dots.
struct VoiceBars: View {
    let level: Float
    let on: Bool
    private static let shape: [CGFloat] = [0.5, 0.8, 1, 0.7, 0.45]
    var body: some View {
        HStack(spacing: 2.5) {
            ForEach(0..<5, id: \.self) { i in
                Capsule().fill(on ? Look.text : Look.quiet).opacity(on ? 1 : 0.5)
                    .frame(width: 3, height: 3 + 15 * CGFloat(min(level * 1.6, 1)) * Self.shape[i])
                    .animation(.easeOut(duration: 0.09 + Double(i % 3) * 0.03), value: level)
            }
        }
        .frame(height: 18).accessibilityHidden(true)
    }
}

struct PillButton: ButtonStyle {
    let solid: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13, weight: .medium)).foregroundStyle(solid ? Look.surface : Look.text)
            .padding(.horizontal, 14).frame(height: 30).background(solid ? Look.text : Look.wash, in: Capsule())
            .opacity(configuration.isPressed ? 0.7 : 1).contentShape(Capsule())
    }
}

struct RoundButton: ButtonStyle {
    let solid: Bool
    var bare = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.foregroundStyle(solid ? Look.surface : bare ? Look.quiet : Look.text)
            .frame(width: 28, height: 28).background(solid ? Look.text : bare ? .clear : Look.wash, in: Circle())
            .opacity(configuration.isPressed ? 0.7 : 1).contentShape(Circle())
    }
}
