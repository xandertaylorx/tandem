import AppKit
import SwiftUI
import TandemCore

/// An ordinary window. Tandem only appears in the Dock while it is open.
@MainActor
final class ChatWindow: NSObject, NSWindowDelegate {
    let model: ChatModel
    let side = Side()
    private let openSettings: () -> Void
    private(set) var window: NSWindow?

    /// Return sends. With Shift it starts a new line instead.
    private final class Window: NSWindow {
        var onPaste: () -> Bool = { false }
        var onUp: () -> Bool = { false }
        var onEscape: () -> Bool = { false }
        private var writing: NSTextView? { (firstResponder as? NSTextView).flatMap { $0.isFieldEditor && !$0.hasMarkedText() ? $0 : nil } }
        override func performKeyEquivalent(with e: NSEvent) -> Bool {
            if e.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, e.charactersIgnoringModifiers == "v", !(firstResponder is TerminalView), onPaste() { return true }
            return super.performKeyEquivalent(with: e)
        }
        override func sendEvent(_ e: NSEvent) {
            if e.type == .keyDown, e.keyCode == 126, let t = writing, t.string.isEmpty, onUp() { return }
            if e.type == .keyDown, e.keyCode == 53, !(firstResponder is TerminalView), (firstResponder as? NSTextView)?.hasMarkedText() != true, onEscape() { return }
            if e.type == .keyDown, e.keyCode == 36, e.modifierFlags.contains(.shift), let t = firstResponder as? NSTextView, t.isFieldEditor, !t.hasMarkedText() {
                t.insertNewlineIgnoringFieldEditor(nil)
            } else { super.sendEvent(e) }
        }
    }

    private let voice: Voice?
    /// Told when the window becomes, or stops being, what the user is using.
    var onFront: (Bool) -> Void = { _ in }
    private var left: NSObjectProtocol?

    init(model: ChatModel, voice: Voice? = nil, openSettings: @escaping () -> Void) {
        self.model = model
        self.voice = voice
        self.openSettings = openSettings
        super.init()
        left = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.onFront(false) }
        }
    }

    var isFront: Bool { window?.isKeyWindow == true && NSApp.isActive }

    var isOpen: Bool { window.map { $0.isVisible || $0.isMiniaturized } ?? false }

    func make() -> NSWindow {
        if let window { return window }
        let w = Window(contentRect: NSRect(x: 0, y: 0, width: 980, height: 720),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        w.title = "Tandem"
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.isReleasedWhenClosed = false
        w.contentMinSize = NSSize(width: 620, height: 440)
        w.collectionBehavior = [.fullScreenPrimary]
        w.delegate = self
        w.onPaste = { [weak self] in self?.pasted() ?? false }
        w.onUp = { [weak self] in
            guard let m = self?.model, m.editing == nil, m.files.isEmpty, m.draft.isEmpty, m.reply == nil || m.chat?.waiting != nil, m.chat != nil else { return false }
            m.editLast()
            return true
        }
        w.onEscape = { [weak self] in
            // A question has its own use for Esc.
            guard let self, self.model.reply?.ask == nil else { return false }
            if let v = self.voice, v.listening, v.forChat { v.stop(); return true }
            if self.model.editing != nil { self.model.cancelEditing(); return true }
            if self.model.reply != nil { self.model.stop(); return true }
            return false
        }
        let host = NSHostingView(rootView: ChatView(model: model, side: side, settings: model.settings, voice: voice, openSettings: openSettings))
        host.sizingOptions = []
        w.contentView = host
        window = w
        return w
    }

    func show() {
        let first = window == nil, w = make()
        if first { w.center(); w.setFrameAutosaveName("chat") }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        model.visible = true
        if model.selected == nil { model.new() }
    }

    /// Pictures and files go with the message. Words are pasted as usual.
    private func pasted() -> Bool {
        let p = NSPasteboard.general
        if let urls = p.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty { model.attach(urls); return true }
        guard p.string(forType: .string) == nil, let d = p.data(forType: .png) ?? p.data(forType: .tiff) else { return false }
        model.attach(picture: d)
        return true
    }

    func windowDidBecomeKey(_ notification: Notification) { model.saw(); onFront(true) }
    func windowWillClose(_ notification: Notification) {
        if let voice, voice.forChat { voice.stop() }
        onFront(false)
        model.rest()
        NSApp.setActivationPolicy(.accessory)
    }
    func windowDidMiniaturize(_ notification: Notification) { model.visible = false; onFront(false) }
    func windowDidDeminiaturize(_ notification: Notification) { model.visible = true }
}

struct ChatView: View {
    @ObservedObject var model: ChatModel
    @ObservedObject var side: Side
    let settings: Settings
    var voice: Voice?
    let openSettings: () -> Void
    @State private var sidebar = true
    @State private var before: CGFloat?
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        GeometryReader { g in content(g.size.width) }.ignoresSafeArea()
    }

    private func content(_ width: CGFloat) -> some View {
        let beside = side.tab == nil ? 0 : min(max(280, side.width), width - 320)
        // Your chats make room when there is not enough for everything.
        let sidebar = sidebar && width - beside >= 232 + 330
        return HStack(spacing: 0) {
            if sidebar { Sidebar(model: model).frame(width: 232).transition(.move(edge: .leading)) }
            VStack(spacing: 0) {
                header(sidebar)
                if let c = model.chat { Conversation(chat: c, model: model, live: model.reply).id(c.id) } else {
                    Welcome(born: opened, choose: { model.draft = $0.words }).frame(maxWidth: .infinity, maxHeight: .infinity).id(opened)
                }
                if let p = model.problem {
                    Text(p).font(.system(size: 13)).foregroundStyle(Look.problem).textSelection(.enabled).padding(.horizontal, 24).padding(.bottom, 8)
                }
                Composer(model: model, settings: settings, busy: model.reply != nil, stopping: model.reply?.stopped ?? false, voice: voice, openSettings: openSettings)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity).background(Look.surface).modifier(Catches(model: model))
            if side.tab != nil {
                SideView(side: side, model: model).frame(width: beside)
                    .overlay(alignment: .leading) {
                        Rectangle().fill(Look.line).frame(width: 1).padding(.horizontal, 4).contentShape(Rectangle()).offset(x: -4)
                            .onHover { if $0 { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
                            .gesture(DragGesture(coordinateSpace: .global).onChanged { d in
                                if before == nil { before = beside }
                                side.width = (before ?? beside) - d.translation.width
                            }.onEnded { _ in before = nil })
                    }
                    .transition(.move(edge: .trailing))
            }
        }
        .animation(still ? nil : .spring(duration: 0.35, bounce: 0.12), value: side.tab)
        .clipped().ignoresSafeArea().tint(Look.accent).background(Look.surface)
        .onChange(of: model.selected) { if model.selected == nil { opened = Date() } }
        .onChange(of: model.searchRequest) { self.sidebar = true }
    }
    @State private var opened = Date()

    private func header(_ sidebar: Bool) -> some View {
        HStack(spacing: 8) {
            Button { withAnimation(.spring(duration: 0.35, bounce: 0.12)) { self.sidebar.toggle() } } label: { Image(systemName: "sidebar.left").font(.system(size: 14)) }
                .buttonStyle(RoundButton(solid: false, bare: true)).help("Show or hide your chats").accessibilityLabel("Show or hide chats")
            Text(model.chat?.title ?? "").font(Look.words(14)).foregroundStyle(Look.quiet).lineLimit(1)
            Spacer()
            if !sidebar {
                Button(action: model.new) { Image(systemName: "square.and.pencil").font(.system(size: 14)) }
                    .buttonStyle(RoundButton(solid: false, bare: true)).help("New chat (⌘N)").accessibilityLabel("New chat")
            }
            if model.folder != nil {
                Button { side.toggle(.changes) } label: { Image(systemName: "plus.forwardslash.minus").font(.system(size: 13)) }
                    .buttonStyle(RoundButton(solid: false, bare: side.tab != .changes)).help("What has changed").accessibilityLabel("Changes")
            }
            Button { side.toggle(.terminal) } label: { Image(systemName: "terminal").font(.system(size: 13)) }
                .buttonStyle(RoundButton(solid: false, bare: side.tab != .terminal)).help("Terminal (⌘J)").accessibilityLabel("Terminal")
        }
        .padding(.leading, sidebar ? 12 : 84).padding(.trailing, 12).frame(height: 48)
    }
}

// MARK: Your chats

private struct Sidebar: View {
    @ObservedObject var model: ChatModel
    @State private var search = ""
    @FocusState private var searching: Bool
    @State private var renaming: UUID?
    @State private var title = ""
    @State private var deleting: Chat?
    @State private var over: UUID?
    @State private var asked = 0
    @Namespace private var drop
    @Environment(\.accessibilityReduceMotion) private var still

    private var found: [Chat] {
        search.isEmpty ? model.chats : model.chats.filter { c in
            c.title.localizedCaseInsensitiveContains(search) || c.messages.contains { $0.text.localizedCaseInsensitiveContains(search) }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button(action: model.new) {
                Label("New chat", systemImage: "square.and.pencil").font(.system(size: 13, weight: .medium)).foregroundStyle(Look.text)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).frame(height: 34)
                    .background(Look.wash, in: Capsule()).contentShape(Capsule())
            }.buttonStyle(.plain).help("New chat (⌘N)")
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(Look.quiet).accessibilityHidden(true)
                TextField("Search chats", text: $search).textFieldStyle(.plain).font(.system(size: 13)).focused($searching)
                if !search.isEmpty { Button { search = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 11)).foregroundStyle(Look.quiet) }.buttonStyle(.plain).accessibilityLabel("Clear search") }
            }.padding(.horizontal, 12)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    let groups = Chat.grouped(found)
                    if groups.isEmpty {
                        Text(search.isEmpty ? "Your chats will be kept here, on this Mac." : "Nothing found.").font(.system(size: 12)).foregroundStyle(Look.quiet).padding(12)
                    }
                    ForEach(groups, id: \.name) { g in
                        Text(g.name).font(.system(size: 11, weight: .medium)).foregroundStyle(Look.quiet).padding(.leading, 12).padding(.top, 10).padding(.bottom, 3)
                        ForEach(g.chats) { row($0) }
                    }
                }
                .animation(still ? nil : .spring(duration: 0.38, bounce: 0.25), value: model.selected)
            }.scrollIndicators(.never)
        }
        .padding(.top, 52).padding(.horizontal, 10).background(Look.side)
        .overlay(alignment: .trailing) { Rectangle().fill(Look.line).frame(width: 1) }
        .onAppear { if model.searchRequest != asked { asked = model.searchRequest; searching = true } }
        .onChange(of: model.searchRequest) { asked = model.searchRequest; searching = true }
        .alert("Rename chat", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $title)
            Button("Rename") { if let renaming { model.rename(renaming, title) } }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Delete “\(deleting?.title ?? "")”?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Delete", role: .destructive) { if let deleting { model.delete(deleting.id) } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("It can’t be brought back.") }
    }

    private func row(_ c: Chat) -> some View {
        let on = c.id == model.selected
        return Button { model.select(c.id) } label: {
            HStack(spacing: 4) {
                Text(c.title).font(.system(size: 13)).foregroundStyle(Look.text).lineLimit(1)
                Spacer(minLength: 0)
                if model.asking.contains(c.id), !on { Text("Asking").font(.system(size: 11)).foregroundStyle(Look.accent) }
                else if model.live[c.id] != nil, !on { Circle().fill(Look.accent).frame(width: 6, height: 6).accessibilityLabel("Answering") }
                else if model.unseen.contains(c.id), !on { Circle().strokeBorder(Look.accent, lineWidth: 1.5).frame(width: 7, height: 7).accessibilityLabel("New answer") }
                if c.waiting != nil, !on { Text("\(c.waiting?.count ?? 0)").font(.system(size: 11)).foregroundStyle(Look.quiet).help("Waiting to be sent") }
            }
            .padding(.horizontal, 12).frame(height: 32)
            .background { if on { Capsule().fill(Look.said).matchedGeometryEffect(id: "on", in: drop) } else if over == c.id { Capsule().fill(Look.wash) } }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
        .onHover { if $0 { over = c.id } else if over == c.id { over = nil } }
        .contextMenu {
            Button(c.pinned == true ? "Unpin" : "Pin") { model.pin(c.id) }
            Button("Rename…") { title = c.title; renaming = c.id }
            Divider()
            Button("Copy as Markdown") { model.copyChat(c) }
            Button("Export…") { model.export(c) }
            Divider()
            Button("Delete…", role: .destructive) { deleting = c }
        }
    }
}

// MARK: The conversation

private struct Conversation: View {
    let chat: Chat
    let model: ChatModel
    let live: LiveReply?
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var away = false
    @State private var jumps = 0
    /// How many messages are shown. A chat opens at its end at once, a few earlier ones follow while you read, and the rest
    /// of a very long one waits to be asked for.
    @State private var shown = 6
    private static let plenty = 40

    var body: some View {
        GeometryReader { g in
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if shown >= Self.plenty, chat.messages.count > shown {
                        Button("Show earlier messages") { shown += 80 }.buttonStyle(QuietButton()).frame(maxWidth: .infinity)
                    }
                    ForEach(chat.messages.suffix(shown)) { m in
                        if m.role == .user { Said(message: m, pours: m.id == model.fresh && !still, store: model.store, edit: live == nil ? { model.edit(m.id) } : nil).opacity(fades(m) ? 0.4 : 1) } else {
                            Answer(message: m, last: m.id == chat.messages.last?.id && live == nil, retry: model.retry,
                                   undo: model.undoable[m.id].map { c in (c.count, { model.undo(m.id) }) }).opacity(fades(m) ? 0.4 : 1)
                        }
                    }
                    if let live { Arriving(live: live, decide: { model.decide($0, always: $1) }).id(live.id) }
                }
                .padding(.horizontal, 28).padding(.top, 18).padding(.bottom, 24).frame(maxWidth: 780).frame(maxWidth: .infinity)
                .frame(minHeight: g.size.height, alignment: .top)
                .background(Follow(sent: model.fresh, jumps: jumps, away: { a in DispatchQueue.main.async { away = a } }))
            }
            .task { while shown < Self.plenty, shown < chat.messages.count { try? await Task.sleep(for: .milliseconds(60)); if Task.isCancelled { return }; shown += 2 }; shown = max(shown, Self.plenty) }
            .environment(\.column, min(780, g.size.width) - 56)
            // Words slip out of sight softly at both ends.
            .overlay(alignment: .top) { edge(.top, 14) }.overlay(alignment: .bottom) { edge(.bottom, 24) }
            .overlay(alignment: .bottom) { if away { JumpDrop { jumps += 1 }.padding(.bottom, 10).transition(.scale(scale: 0.3, anchor: .bottom).combined(with: .opacity)) } }
            .animation(still ? nil : .easeOut(duration: 0.18), value: away)
        }
    }

    /// About to be replaced by the message being written again.
    private func fades(_ m: Chat.Message) -> Bool {
        guard let e = model.editing, let from = chat.messages.firstIndex(where: { $0.id == e }), let i = chat.messages.firstIndex(where: { $0.id == m.id }) else { return false }
        return i >= from
    }

    private func edge(_ side: UnitPoint, _ height: CGFloat) -> some View {
        LinearGradient(colors: [Look.surface, Look.surface.opacity(0)], startPoint: side, endPoint: side == .top ? .bottom : .top).frame(height: height).padding(.trailing, 16).allowsHitTesting(false)
    }
}

private struct Said: View {
    let message: Chat.Message
    let pours: Bool
    let store: ChatStore
    var edit: (() -> Void)?
    @State private var over = false
    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            if let f = message.files, !f.isEmpty { Files(files: f, store: store) }
            if !message.text.isEmpty { bubble }
        }.frame(maxWidth: .infinity, alignment: .trailing).contentShape(Rectangle()).onHover { over = $0 }
    }
    private var bubble: some View {
        HStack(spacing: 2) {
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                if let edit { Button(action: edit) { Image(systemName: "pencil").font(.system(size: 12)) }.buttonStyle(QuietButton()).help("Edit and send again").accessibilityLabel("Edit message") }
                CopyButton(text: message.text).labelStyle(.iconOnly)
            }.frame(width: 60, alignment: .trailing).opacity(over ? 1 : 0)
            if pours {
                Clock(born: message.date, life: Pour.life, animate: true) { t in words.opacity(Wet.ramp(t, 0.12, 0.34)).background(Pour(t: t)) }
            } else { words.background(Look.said, in: RoundedRectangle(cornerRadius: 20, style: .circular)) }
        }
    }
    @ViewBuilder private var words: some View {
        // Code that was pasted in reads as code.
        if message.text.contains("```") { Reply(text: message.text).equatable().padding(.horizontal, 16).padding(.vertical, 12) } else { plain }
    }
    private var plain: some View {
        Text(message.text).font(Look.words(16)).lineSpacing(4).foregroundStyle(Look.text).textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 16).padding(.vertical, 10)
    }
}

private struct Answer: View {
    let message: Chat.Message
    let last: Bool
    let retry: () -> Void
    /// How many files it changed, and how to put them back.
    var undo: (Int, () -> Void)?
    @State private var over = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let parts = message.parts { Parts(parts: parts) } else if !message.text.isEmpty { Reply(text: message.text).equatable() }
            if message.parts?.contains(where: { $0.step?.links != nil }) == true, case let cited = Web.cited(in: message.text), !cited.isEmpty { Sources(links: cited).padding(.top, 2) }
            if let p = message.problem { Text(p).font(Look.words(15)).foregroundStyle(Look.problem).textSelection(.enabled) }
            if message.undone == true { Text("Changes undone").font(.system(size: 12)).foregroundStyle(Look.quiet) }
            if message.stopped == true { Text("Stopped").font(.system(size: 12)).foregroundStyle(Look.quiet) }
            HStack(spacing: 2) {
                if !message.text.isEmpty { CopyButton(text: message.text) }
                if last { Button(action: retry) { Label("Try again", systemImage: "arrow.clockwise") }.buttonStyle(QuietButton()) }
                if let undo { Button(action: undo.1) { Label(undo.0 == 1 ? "Undo 1 file" : "Undo \(undo.0) files", systemImage: "arrow.uturn.backward") }.buttonStyle(QuietButton()).help("Puts the files back as they were") }
                if let m = message.model { Text(m).font(.system(size: 12)).foregroundStyle(Look.quiet).padding(.leading, 6) }
            }
            .padding(.leading, -7).opacity(over || last ? 1 : 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()).onHover { over = $0 }
    }
}

private struct Arriving: View {
    @ObservedObject var live: LiveReply
    let decide: (Bool, Bool) -> Void
    var body: some View {
        let pieces = Deed.withoutGuesses(Deed.split(live.shown))
        VStack(alignment: .leading, spacing: 10) {
            Parts(parts: live.parts, ask: live.ask, decide: decide, fresh: true, more: more(pieces.first))
            ForEach(Array(pieces.enumerated()), id: \.offset) { i, p in
                switch p {
                case .words(let t): Reply(text: t, arriving: live.finished == nil && i == pieces.count - 1, fresh: true).equatable()
                case .deed(let d): StepRow(step: Step(d), joined: i + 1 < pieces.count && more(pieces[i + 1]))
                case .unfinished(let what, let about): StepRow(step: coming(what, about))
                }
            }
            // Something already shows that it is busy, or it is your turn.
            if live.ask == nil, !live.parts.contains(where: { $0.step?.state == .running }), !drawing(pieces.last) {
                Simmer(ending: live.finished).padding(.leading, -10).padding(.vertical, -8)
                    .accessibilityElement().accessibilityLabel("Answering")
            }
        }
    }

    private func more(_ p: Deed.Piece?) -> Bool { switch p { case .deed, .unfinished: return true; default: return false } }

    /// A drawing on its way has a drop of its own.
    private func drawing(_ p: Deed.Piece?) -> Bool {
        guard case .words(let t) = p, !t.hasSuffix("```"), let r = t.range(of: "```", options: .backwards) else { return false }
        return Drawn.draws(String(t[r.upperBound...].prefix { !$0.isNewline }).trimmingCharacters(in: .whitespaces))
    }

    /// An action that is still being written, shown by its name instead of as code.
    private func coming(_ what: String, _ about: String) -> Step {
        switch what {
        case "write": return Step(.write(about, ""))
        case "edit": return Step(.edit(about, old: "", new: ""))
        case "read": return Step(.read(about, from: nil, to: nil))
        case "search": return Step(.search(about, in: ""))
        case "list": return Step(.list(about))
        case "folder": return Step(.folder(about, new: false))
        case "web": return Step(.web(about))
        case "page": return Step(.page(about))
        default: return Step(.run(about))
        }
    }
}

private struct Parts: View {
    let parts: [Chat.Part]
    var ask: LiveReply.Ask?
    var decide: (Bool, Bool) -> Void = { _, _ in }
    var fresh = false
    /// Another step is on its way after these.
    var more = false
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(parts.enumerated()), id: \.element.id) { i, p in
                if let s = p.step {
                    StepRow(step: s, ask: ask?.step == s.id ? ask : nil, joined: i + 1 < parts.count ? parts[i + 1].step != nil : more, decide: decide)
                } else if let t = p.text { Reply(text: t, fresh: fresh).equatable() }
            }
        }
    }
}

// MARK: Writing

private struct Composer: View {
    @ObservedObject var model: ChatModel
    @ObservedObject var settings: Settings
    let busy: Bool
    let stopping: Bool
    var voice: Voice?
    let openSettings: () -> Void
    @FocusState private var focused: Bool
    @State private var anchor = ScreenAnchor.Holder()
    @State private var folderAnchor = ScreenAnchor.Holder()
    @State private var editsAnchor = ScreenAnchor.Holder()
    private var empty: Bool { model.files.isEmpty && model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(spacing: 6) {
            if let w = model.chat?.waiting { Waiting(model: model, messages: w).padding(.horizontal, 8) }
            box
        }
        .frame(maxWidth: 740).padding(.horizontal, 20).padding(.bottom, 18).padding(.top, 6)
        .onAppear { focused = true }.onChange(of: model.focusRequest) { focused = true }
        .task(id: settings.provider) { try? await settings.loadCatalog() }
    }

    private var box: some View {
        VStack(alignment: .leading, spacing: 6) {
            if model.editing != nil {
                HStack(spacing: 6) {
                    Image(systemName: "pencil").font(.system(size: 11))
                    Text("Sending replaces this message and everything after it. Changed files stay as they are.").lineLimit(2)
                    Spacer(minLength: 4)
                    Button("Cancel", action: model.cancelEditing).buttonStyle(QuietButton()).help("Esc")
                }.font(.system(size: 12)).foregroundStyle(Look.quiet).padding(.leading, 6)
            }
            if !model.files.isEmpty { Files(files: model.files, store: model.store, remove: model.detach).padding(.leading, 4).padding(.top, 2) }
            TextField(busy ? "Write the next message" : "Message Tandem", text: $model.draft, axis: .vertical)
                .textFieldStyle(.plain).font(Look.words(16)).lineSpacing(3).foregroundStyle(Look.text).lineLimit(1...9).focused($focused)
                .onSubmit { model.send(); focused = true }
                .padding(.leading, 6).padding(.top, 4)
            // In a narrow window the folder and the asking show as pictures alone.
            ViewThatFits(in: .horizontal) { controls(short: false); controls(short: true) }
        }
        .padding(10)
        .background(Look.raised, in: RoundedRectangle(cornerRadius: 24, style: .circular))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .circular).strokeBorder(Look.line))
        .shadow(color: .black.opacity(0.06), radius: 10, y: 3)
    }

    private func controls(short: Bool) -> some View {
            HStack(spacing: short ? 2 : 8) {
                Button(action: model.chooseFiles) { Image(systemName: "plus").font(.system(size: 13)) }
                    .buttonStyle(RoundButton(solid: false, bare: true)).help("Attach files or pictures (⌘U). You can also drop or paste them.").accessibilityLabel("Attach files").padding(.trailing, short ? 0 : -6)
                Button { pop(folders(), folderAnchor) } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "folder").font(.system(size: 11))
                        if !short { Text(folderName).lineLimit(1).fixedSize() }
                    }
                }
                .buttonStyle(QuietButton()).background(ScreenAnchor(holder: folderAnchor)).help("The folder to work in").accessibilityLabel("Folder: \(model.folder ?? "none")")
                if model.folder != nil {
                    Button { pop(edits(), editsAnchor) } label: {
                        if short { Image(systemName: model.editsFreely ? "pencil" : "hand.raised").font(.system(size: 11)) }
                        else { Label(model.editsFreely ? "Edits freely" : "Asks first", systemImage: "chevron.down").labelStyle(Trailing()).fixedSize() }
                    }
                        .buttonStyle(QuietButton()).background(ScreenAnchor(holder: editsAnchor)).help("Whether to ask before changing files").accessibilityLabel(model.editsFreely ? "Edits freely" : "Asks first")
                }
                Button { settings.web.toggle() } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "globe").font(.system(size: 11)).foregroundStyle(settings.web ? Look.accent : Look.quiet)
                        if !short { Text(settings.web ? "Web on" : "Web off").fixedSize() }
                    }
                }
                .buttonStyle(QuietButton()).help(settings.web ? "Can look things up with \(Web.engine(settings.provider)). Click to switch off." : "Does not look anything up. Click to switch on.")
                .accessibilityLabel("Web search").accessibilityValue(settings.web ? "On" : "Off")
                Button { pop(OptionsMenu.models(settings, openSettings: openSettings), anchor) } label: { Label(model.modelName, systemImage: "chevron.down").labelStyle(Trailing()).lineLimit(1).fixedSize() }
                    .buttonStyle(QuietButton()).background(ScreenAnchor(holder: anchor)).help("Which model answers").accessibilityLabel("Model: \(model.modelName)")
                Spacer(minLength: 4)
                if let voice { MicButton(voice: voice, model: model) }
                if busy {
                    Button(action: model.stop) { Image(systemName: "stop.fill").font(.system(size: 10)) }
                        .buttonStyle(RoundButton(solid: true)).disabled(stopping).help("Stop (Esc)").accessibilityLabel("Stop")
                }
                if !busy || !empty {
                    Button(action: model.send) { SendDrop(full: !empty) }.buttonStyle(.plain).disabled(empty).help(busy ? "Sends when this answer is done (Return)" : "Send (Return)").accessibilityLabel(busy ? "Send next" : "Send")
                }
            }
    }

    private var folderName: String {
        guard let f = model.folder else { return "No folder" }
        let name = NSString(string: f).lastPathComponent
        return name.count > 24 ? name.prefix(11) + "…" + name.suffix(11) : name
    }

    private func pop(_ menu: NSMenu, _ under: ScreenAnchor.Holder) {
        guard let v = under.view, let w = v.window else { return }
        let r = w.convertToScreen(v.convert(v.bounds, to: nil))
        menu.popUp(positioning: nil, at: NSPoint(x: r.minX, y: r.minY - 4), in: nil)
    }

    private func folders() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for f in model.recentFolders { menu.addItem(OptionsMenu.Item(NSString(string: f).abbreviatingWithTildeInPath, on: f == model.folder) { model.open(folder: f) }) }
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        menu.addItem(OptionsMenu.Item("Choose a folder…") {
            let p = NSOpenPanel()
            p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
            p.prompt = "Work here"
            p.message = "Tandem can read this folder and send files from it to the model you choose."
            if p.runModal() == .OK, let u = p.url { model.open(folder: u.path) }
        })
        if let f = model.folder {
            menu.addItem(OptionsMenu.Item("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: f)]) })
            menu.addItem(OptionsMenu.Item("Close this folder") { model.open(folder: nil) })
        }
        return menu
    }

    private func edits() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(OptionsMenu.Item("Ask before changing files", on: !model.editsFreely) { model.setEditsFreely(false) })
        menu.addItem(OptionsMenu.Item("Change files without asking", on: model.editsFreely) { model.setEditsFreely(true) })
        menu.addItem(.separator())
        let note = NSMenuItem(title: "Commands are always asked about", action: nil, keyEquivalent: "")
        note.isEnabled = false
        menu.addItem(note)
        return menu
    }

    private struct Trailing: LabelStyle {
        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: 5) { configuration.title; configuration.icon.font(.system(size: 9, weight: .semibold)) }
        }
    }
}
