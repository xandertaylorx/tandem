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
    /// The chat window is what is being used, so the panel keeps out of its way until it is left.
    private var chatFront = false
    private var lent = false
    /// Takes down what is said, if the chat is where it should go.
    var chatTalks: () -> Bool = { false }
    private var spoke = false
    /// When something said was last taken.
    @Published private(set) var taken: Date?
    private var settling: Task<Void, Never>?
    private var watching: Set<AnyCancellable> = []
    /// When the question on show was asked.
    @Published var asked = Date.distantPast
    let agent: Agent
    let voice: Voice
    let settings: Settings
    var openSettings: () -> Void = {}
    var openChat: () -> Void = {}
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
        // This runs just before the panel changes, while it still has its old size.
        agent.$approval.sink { [weak self] next in
            MainActor.assumeIsolated {
                guard let self, (next == nil) != (self.agent.approval == nil) else { return }
                if next != nil { self.asked = Date(); return }
                guard self.panel.isVisible, !self.compact, !self.tucked, !self.agent.inPanel, let f = self.agent.overlay.panelFrame() else { return }
                self.agent.overlay.play(.answered(f))
            }
        }.store(in: &watching)
        agent.overlay.model.level = { [weak voice] in voice?.level ?? 0 }
        voice.$partial.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] words in
            MainActor.assumeIsolated {
                guard let self else { return }
                guard self.settings.showsWords, self.compact, self.voice.listening, !self.voice.forChat, !words.isEmpty, let f = self.agent.overlay.panelFrame() else { return self.agent.overlay.lift() }
                self.agent.overlay.hear(words, beside: f, leftwards: self.settings.corner == "right")
            }
        }.store(in: &watching)
        agent.releaseKeyboard = { [weak self] in self?.releaseKeyboard() ?? true }
        agent.speak = { [weak self] text in if self?.settings.speak == true { self?.voice.say(text) } }
        agent.onHide = { [weak self] in self?.hide() }
        agent.onStop = { [weak voice] in voice?.stop(); voice?.hush() }
        voice.onUtterance = { [weak self] heard in self?.spoke = true; self?.agent.submit(heard); self?.burst() }
        voice.names = { [weak agent] in await agent?.names() ?? [] }
        // Published values change just after these run.
        settings.$talkKey.map { _ in () }.merge(with: settings.$choosingTalkKey.map { _ in () }).receive(on: DispatchQueue.main)
            .sink { [weak self] in MainActor.assumeIsolated { self?.claimTalkKey() } }.store(in: &watching)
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
            MainActor.assumeIsolated { self?.talkAnywhere(e); return self?.handle(e) ?? false } ? nil : e
        }
    }

    /// The drop that was listening bursts once what was said has been taken.
    private func burst() {
        guard compact, panel.isVisible, let f = agent.overlay.panelFrame() else { return }
        taken = Date()
        agent.overlay.play(.heard(CGPoint(x: f.midX, y: f.midY), PanelView.blobRadius))
    }

    /// A bubble while listening or carrying out something that was said, then back to how it was.
    private func settle() {
        settling?.cancel()
        // The panel stays as it is under an open menu.
        guard !menuOpen else { return }
        rest(after: 5)
        if (voice.listening && !voice.forChat) || (agent.running && spoke) {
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
        guard chatFront || (settings.tucks && !tucked) else { return }
        resting = Task {
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            if chatFront { lend(); return }
            guard idle else { return }
            _ = releaseKeyboard()
            tucked = true
        }
    }

    func chat(front: Bool) {
        chatFront = front
        if front { lend() } else if lent { comeBack(tucked: settings.tucks) }
    }

    private func lend() {
        guard panel.isVisible, !panel.isKeyWindow, !compact, !menuOpen, draft.isEmpty, !agent.running, agent.approval == nil, !agent.inPanel else { return }
        lent = true
        panel.orderOut(nil)
    }

    /// Shows the panel again without taking the keyboard.
    func comeBack(tucked away: Bool = false) {
        lent = false
        tucked = away
        guard !panel.isVisible else { return }
        place(on: NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main)
        compact = false
        panel.orderFrontRegardless()
        rest(after: 5)
    }

    /// Development only.
    var shown: String { !panel.isVisible ? "away" : tucked ? "handle" : "bar" }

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
        guard !settings.choosingTalkKey else { return }
        if e.type == .flagsChanged, settings.talkKey.pressed(code: e.keyCode, flags: CGEventFlags(rawValue: UInt64(e.modifierFlags.rawValue))) {
            beginTalk(after: 160)
        } else if e.type != .keyUp, settings.talkKey.isModifier {
            endTalkHold(cancelled: e.type == .keyDown)
        }
    }

    private func beginTalk(after wait: Int) {
        talkHold?.cancel()
        talkHold = Task {
            try? await Task.sleep(for: .milliseconds(wait))
            guard !Task.isCancelled, !voice.listening else { return }
            talkingAnywhere = true
            if chatTalks() { return }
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
    }

    private func endTalkHold(cancelled: Bool) {
        talkHold?.cancel()
        guard talkingAnywhere else { return }
        talkingAnywhere = false
        if cancelled { voice.stop() } else { voice.release() }
    }

    /// A key that is not a modifier has to be claimed, or it would also do its usual job in the app in front.
    private var talkHotKey: HotKey?
    private func claimTalkKey() {
        talkHotKey = nil
        settings.talkKeyTaken = false
        guard !settings.choosingTalkKey, !settings.talkKey.isModifier else { return }
        talkHotKey = HotKey(settings.talkKey, pressed: { [weak self] in MainActor.assumeIsolated { self?.beginTalk(after: 0) } },
                            released: { [weak self] in MainActor.assumeIsolated { self?.endTalkHold(cancelled: false) } })
        settings.talkKeyTaken = talkHotKey == nil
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
        lent = false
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
        lent = false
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

/// Warm paper and soft ink, one clay colour that always means Tandem, and a serif for words that are read.
enum Look {
    private static func pair(_ light: UInt32, _ dark: UInt32, _ a: CGFloat = 1, _ b: CGFloat = 1) -> Color {
        Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? tone(dark, b) : tone(light, a) })
    }
    static func tone(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
    }
    static let surface = pair(0xFAF9F5, 0x1F1E1D)
    static let text = pair(0x141413, 0xFAF9F5)
    static let quiet = pair(0x6B6860, 0xB0AEA5)
    static let line = pair(0x141413, 0xFAF9F5, 0.1, 0.12)
    static let wash = pair(0x141413, 0xFAF9F5, 0.06, 0.09)
    static let problem = pair(0xA8341F, 0xF0917C)
    static let accent = pair(0xD97757, 0xD97757)
    static func words(_ size: CGFloat) -> Font { .system(size: size, design: .serif) }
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
    static let blobRadius: CGFloat = 30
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
        .background(surface.shadow(color: .black.opacity(0.06), radius: 1, y: 0.5)
            .shadow(color: .black.opacity(away ? 0.16 : 0.13), radius: away ? 2 : 15, y: away ? 1 : 5).opacity(small ? 0 : 1))
        .overlay {
            Clock(born: controller.asked, life: agent.approval == nil ? 0 : Drip.life, animate: !still) { t in
                shape.strokeBorder(Look.line).opacity(small ? 0 : agent.approval == nil || still ? 1 : Wet.ramp(t, 0.7, Drip.life))
            }.id(controller.asked)
        }
        .clipShape(shape.inset(by: -20))
        // A question pours out of the bar by itself. Anything else moving would carry its buttons along.
        .animation(still || agent.approval != nil ? nil : .spring(duration: 0.42, bounce: 0.28), value: small)
        .animation(still || agent.approval != nil ? nil : .spring(duration: 0.4, bounce: 0.24), value: away)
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
            Capsule().fill(Look.accent).frame(width: 26, height: 3).frame(width: Self.handleWidth, height: 9).contentShape(Rectangle())
        }
        .buttonStyle(.plain).transition(.opacity).help("Tandem").accessibilityLabel("Open Tandem")
    }

    /// Only shows that it is listening, or working. Click it for the full panel.
    private var bubble: some View {
        Button(action: controller.expand) {
            VoiceBlob(level: voice.level, listening: voice.listening, busy: !voice.listening && [.thinking, .acting, .watching].contains(agent.phase),
                      faded: agent.phase == .paused || agent.phase == .suspended, radius: Self.blobRadius, taken: controller.taken)
                .frame(width: Self.bubbleWidth, height: Self.bubbleWidth).contentShape(Circle())
        }
        .buttonStyle(.plain).transition(.opacity)
        .help(voice.listening ? "Listening. Click to stop." : "Working. Click for the panel.")
        .accessibilityLabel(voice.listening ? "Listening. Stop and open the panel" : "Working. Open the panel")
    }

    private var full: some View {
        VStack(alignment: .leading, spacing: 0) {
            bar
            if let p = voice.problem { note(p, Look.problem) }
            if let a = agent.approval {
                Clock(born: controller.asked, life: Drip.life, animate: !still) { t in
                    question(a).opacity(Wet.ramp(t, Drip.ready, 0.3)).allowsHitTesting(t > Drip.ready)
                }.id(controller.asked)
            } else if agent.inPanel { answer }
            if showsActivity { activity }
        }
    }

    /// What everything sits on.
    @ViewBuilder private var surface: some View {
        if agent.approval != nil, !still {
            GeometryReader { g in
                Clock(born: controller.asked, life: Drip.life, animate: true) { t in
                    if t < Drip.life { Drip(size: g.size, t: t) } else { shape.fill(Look.surface) }
                }.id(controller.asked)
            }
        } else { shape.fill(Look.surface) }
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 24, style: .circular) }

    private var bar: some View {
        HStack(spacing: 6) {
            TandemMark(phase: agent.phase, listening: voice.listening, level: voice.level)
            TextField("", text: $controller.draft)
                .textFieldStyle(.plain).font(Look.words(16)).foregroundStyle(Look.text).focused($focused).onSubmit(controller.send)
                .background(alignment: .leading) {
                    // The empty field doubles as the status line.
                    if controller.draft.isEmpty {
                        Text(prompt).font(Look.words(16)).foregroundStyle(Look.quiet).lineLimit(1)
                            .truncationMode(voice.listening ? .head : .tail).allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                .accessibilityLabel("Request").accessibilityHint(prompt)
            // While it works, only what you might need in a hurry.
            if !agent.running { more }
            Button { voice.toggle() } label: { Image(systemName: voice.listening ? "mic.fill" : "mic").font(.system(size: 13)) }
                .buttonStyle(RoundButton(solid: voice.listening, bare: true)).help("Talk (⌘D here, or hold \(settings.talkKey.name) in any app)")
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
        .padding(.leading, 12).padding(.trailing, 9).frame(height: 48)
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
        Text(text).font(Look.words(15)).lineSpacing(4).foregroundStyle(color).textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 44).padding(.trailing, 20).padding(.bottom, 18)
    }

    private func question(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollView {
                Text(text).font(Look.words(15)).lineSpacing(4).foregroundStyle(Look.text)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            }.frame(maxHeight: 180).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                Button("Go ahead") { agent.decide(true) }.buttonStyle(PillButton(solid: true))
                Button("Don’t") { agent.decide(false) }.buttonStyle(PillButton(solid: false))
            }
        }
        .padding(.leading, 44).padding(.trailing, 20).padding(.bottom, 18)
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
    @State private var over = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.foregroundStyle(solid ? Look.surface : bare && !over ? Look.quiet : Look.text)
            .frame(width: 28, height: 28).background(solid ? Look.accent : bare && !over ? .clear : Look.wash, in: Circle())
            .scaleEffect(configuration.isPressed ? 0.92 : 1).opacity(configuration.isPressed ? 0.7 : 1).contentShape(Circle()).onHover { over = $0 }
    }
}
