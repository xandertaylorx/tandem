import AppKit
import AVFoundation
import Speech
import SwiftUI
import TandemCore

struct SettingsView: View {
    @ObservedObject var settings: Settings
    let journal: Journal
    @State var tab = "model"

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) { ForEach(Self.tabs, id: \.0) { pick($0.0, $0.1, $0.2) } }.padding(.top, 10).padding(.bottom, 4)
            Group {
                switch tab {
                case "behavior": BehaviorSettings(settings: settings)
                case "memory": MemorySettings(settings: settings)
                case "permissions": PermissionSettings(settings: settings)
                case "feedback": FeedbackSettings(settings: settings, journal: journal)
                default: ModelSettings(settings: settings)
                }
            }
            .scrollContentBackground(.hidden).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 540, height: 460).background(Look.surface).tint(Look.accent)
    }

    private static let tabs = [("model", "Model", "cpu"), ("behavior", "Behavior", "cursorarrow.motionlines"), ("memory", "Memory", "brain"),
                               ("permissions", "Permissions", "lock.shield"), ("feedback", "Feedback", "text.bubble")]
    @Namespace private var drop
    @Environment(\.accessibilityReduceMotion) private var still

    private func pick(_ id: String, _ name: String, _ icon: String) -> some View {
        let on = tab == id
        return Button { withAnimation(still ? nil : .spring(duration: 0.38, bounce: 0.25)) { tab = id } } label: {
            Label(name, systemImage: icon).font(.system(size: 12.5, weight: on ? .medium : .regular)).foregroundStyle(on ? Look.text : Look.quiet)
                .padding(.horizontal, 11).frame(height: 30).background { if on { Capsule().fill(Look.said).matchedGeometryEffect(id: "tab", in: drop) } }.contentShape(Capsule())
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct ModelSettings: View {
    @ObservedObject var settings: Settings
    @State private var status = ""
    @State private var failed = false
    @State private var checking = false
    @State private var key = ""

    private var kind: ProviderKind { settings.provider }
    private var available: [String] { settings.catalog[kind.rawValue] ?? [] }
    private func binding(_ path: ReferenceWritableKeyPath<Settings, [String: String]>) -> Binding<String> {
        Binding(get: { settings[keyPath: path][kind.rawValue] ?? "" }, set: { settings[keyPath: path][kind.rawValue] = $0 })
    }

    var body: some View {
        Form {
            Section {
                Picker("Use", selection: $settings.provider) { ForEach(ProviderKind.allCases) { Text($0.title).tag($0) } }
                if available.isEmpty {
                    TextField("Model", text: binding(\.models), prompt: Text(kind.defaultModel.isEmpty ? "Provider default" : kind.defaultModel))
                } else { ModelPicker(settings: settings) }
                if kind.needsKey || kind == .local {
                    SecureField(kind == .local ? "API key (if it has one)" : "API key", text: $key)
                        .onSubmit { saveKey(); Task { await check() } }
                }
                if ![.claudeSubscription, .chatgptSubscription].contains(kind) {
                    TextField("Address", text: binding(\.urls), prompt: Text(kind.defaultURL))
                }
                if [.chatgptSubscription, .openai, .anthropic].contains(kind) {
                    Toggle("Faster responses, at a higher cost", isOn: $settings.fast)
                }
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    Text(explanation).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        Text(checking ? "Checking…" : status).foregroundStyle(failed && !checking ? .red : .secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if failed && !checking { Button("Try again") { saveKey(); Task { await check() } }.buttonStyle(.link) }
                    }
                }
                .multilineTextAlignment(.leading).font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: load)
        .onChange(of: settings.provider) { load() }
        .onDisappear(perform: saveKey)
    }

    private var explanation: String {
        switch kind {
        case .claudeSubscription: return "Runs your own Claude Code. To sign in, run “claude auth login” in Terminal."
        case .chatgptSubscription: return "Runs Codex, including the copy inside the ChatGPT app, with your own sign-in."
        case .ollama: return "Runs on this Mac. Nothing leaves it."
        case .local: return "Any local server that speaks the OpenAI format, such as LM Studio, vLLM or llama.cpp."
        case .anthropic, .openai: return "Billed to your API account. The key is kept in your Keychain."
        case .compatible: return "Any service that speaks the OpenAI format. For Gemini, use https://generativelanguage.googleapis.com/v1beta/openai"
        }
    }

    private func load() {
        key = kind.needsKey || kind == .local ? Keychain.read(kind.rawValue) : ""
        status = ""
        failed = false
        if !kind.needsKey || !key.isEmpty { Task { await check() } }
    }

    private func saveKey() {
        guard kind.needsKey || kind == .local, key != Keychain.read(kind.rawValue) else { return }
        Keychain.write(kind.rawValue, key.trimmingCharacters(in: .whitespacesAndNewlines))
        settings.onChange?()
    }

    private func check() async {
        let asked = kind
        checking = true
        defer { checking = false }
        do {
            try await settings.loadCatalog()
            let found = settings.catalog[asked.rawValue] ?? []
            guard asked == kind else { return }
            failed = false
            status = asked == .claudeSubscription
                ? (ToolLocator.claude() == nil ? "Claude Code was not found." : "Claude Code is installed.")
                : "Connected. \(found.count) models."
            failed = asked == .claudeSubscription && ToolLocator.claude() == nil
            // A single local model needs no choosing.
            if asked.isLocal, (settings.models[asked.rawValue] ?? "").isEmpty, let first = found.first { settings.models[asked.rawValue] = first }
        } catch {
            guard asked == kind else { return }
            failed = true
            status = error.localizedDescription
        }
    }
}

/// Chooses a model within the current provider.
struct ModelPicker: View {
    @ObservedObject var settings: Settings
    var body: some View {
        Picker("Model", selection: $settings.model) {
            ForEach(settings.modelChoices, id: \.id) { Text($0.title).tag($0.id) }
        }
    }
}

/// Set by pressing it, so it works with any keyboard.
struct TalkKeyRow: View {
    @ObservedObject var settings: Settings
    @State private var monitor: Any?
    @State private var modifier: UInt16?
    @State private var hint = ""

    var body: some View {
        LabeledContent {
            HStack(spacing: 8) {
                Text(settings.choosingTalkKey ? "Press a key…" : settings.talkKey.name).foregroundStyle(.secondary)
                Button(settings.choosingTalkKey ? "Cancel" : "Change…") { if settings.choosingTalkKey { finish() } else { begin() } }
            }
        } label: {
            Text("Hold to talk")
            if !hint.isEmpty { Text(hint) } else if settings.talkKeyTaken { Text("Something else is using that key. Choose another.") }
        }
        .onDisappear(perform: finish)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in if settings.choosingTalkKey { finish() } }
    }

    private func begin() {
        hint = "Any F key, End, Page Down, a combination such as ⌥Space, or ⌘, ⌥ or Ctrl by itself. Esc cancels."
        settings.choosingTalkKey = true
        modifier = nil
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { e in
            MainActor.assumeIsolated { take(e) }
            return nil
        }
    }

    private func take(_ e: NSEvent) {
        let flags = CGEventFlags(rawValue: UInt64(e.modifierFlags.rawValue))
        if e.type == .keyDown {
            modifier = nil
            if e.keyCode == 53 { finish(); return }
            guard let k = TalkKey(key: e.keyCode, modifiers: flags, typed: e.charactersIgnoringModifiers ?? "") else {
                hint = "That key is needed for typing. Add ⌘, ⌥ or Ctrl to it, or choose another."
                return
            }
            choose(k)
        } else if let k = TalkKey(modifier: e.keyCode), k.pressed(code: e.keyCode, flags: flags) {
            // It may be the start of a combination, so wait for it to come up.
            modifier = e.keyCode
        } else if let code = modifier, code == e.keyCode, let k = TalkKey(modifier: code) {
            choose(k)
        } else { modifier = nil }
    }

    private func choose(_ k: TalkKey) { settings.talkKey = k; finish() }

    private func finish() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        hint = ""
        if settings.choosingTalkKey { settings.choosingTalkKey = false }
    }
}

struct BehaviorSettings: View {
    @ObservedObject var settings: Settings
    var body: some View {
        Form {
            Section {
                Picker("Open with", selection: $settings.shortcut) { ForEach(Shortcut.all) { Text($0.id).tag($0.id) } }
                TalkKeyRow(settings: settings)
                Picker("Action speed", selection: $settings.speed) {
                    Text("Deliberate").tag(ActionSpeed.deliberate); Text("Balanced").tag(ActionSpeed.balanced); Text("Fast").tag(ActionSpeed.fast)
                }
                Picker("Send pictures of the screen", selection: $settings.pictures) {
                    Text("When needed").tag(PictureMode.automatic); Text("Every step").tag(PictureMode.always); Text("Never").tag(PictureMode.never)
                }
                Toggle("Read replies aloud", isOn: $settings.speak)
                Toggle("Show your words as you speak", isOn: $settings.showsWords)
                Toggle("Tuck the panel away when it is not being used", isOn: $settings.tucks)
            }
            Section {
                Toggle("Ask before every action", isOn: $settings.confirmAll)
            } footer: {
                Text("Tandem always asks before sending, deleting, paying, granting access or running a command.")
                    .multilineTextAlignment(.leading).font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .formStyle(.grouped)
    }
}

struct MemorySettings: View {
    @ObservedObject var settings: Settings
    var body: some View {
        Form {
            Section("Standing instructions") {
                TextEditor(text: $settings.instructions).font(.body).frame(height: 110).accessibilityLabel("Standing instructions")
                Text("For example: use Apple Mail for email.").font(.callout).foregroundStyle(.secondary)
            }
            Section("Remembered") {
                if settings.memory.isEmpty { Text("Nothing yet. Say “remember that…” to add something.").foregroundStyle(.secondary) }
                ForEach(settings.memory, id: \.self) { item in
                    HStack {
                        Text(item)
                        Spacer()
                        Button { settings.memory.removeAll { $0 == item } } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless).accessibilityLabel("Forget \(item)")
                    }
                }
                if !settings.memory.isEmpty { Button("Forget everything") { settings.memory = [] } }
            }
        }
        .formStyle(.grouped)
    }
}

struct PermissionSettings: View {
    @ObservedObject var settings: Settings
    @State private var tick = 0
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        Form {
            Section {
                row("Accessibility", "Read controls, click and type", AXReader.allowed) {
                    AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
                    open("Privacy_Accessibility")
                }
                row("Screen Recording", "Watch the screen. macOS may ask you to reopen Tandem.", ScreenStream.allowed) {
                    CGRequestScreenCaptureAccess()
                    open("Privacy_ScreenCapture")
                }
                row("Microphone and speech", "Only for voice. Speech is turned into text on this Mac.",
                    AVCaptureDevice.authorizationStatus(for: .audio) == .authorized && SFSpeechRecognizer.authorizationStatus() == .authorized) {
                    SFSpeechRecognizer.requestAuthorization { _ in AVCaptureDevice.requestAccess(for: .audio) { _ in } }
                }
            }
            .id(tick)
            Section("Private apps") {
                Text("Tandem never looks at or controls these. Password managers are always included.")
                    .font(.callout).foregroundStyle(.secondary)
                ForEach(settings.blocked, id: \.self) { id in
                    HStack {
                        Text(name(id))
                        Spacer()
                        Button { settings.blocked.removeAll { $0 == id } } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless).accessibilityLabel("Allow \(name(id))")
                    }
                }
                Button("Add app…", action: add)
            }
        }
        .formStyle(.grouped)
        .onReceive(timer) { _ in tick += 1 }
    }

    private func row(_ title: String, _ detail: String, _ ok: Bool, _ ask: @escaping () -> Void) -> some View {
        HStack {
            Image(systemName: ok ? "checkmark.circle.fill" : "circle.dashed").foregroundStyle(ok ? .green : .secondary)
            VStack(alignment: .leading) { Text(title); Text(detail).font(.callout).foregroundStyle(.secondary) }
            Spacer()
            if ok { Text("Allowed").foregroundStyle(.secondary) } else { Button("Allow…", action: ask) }
        }
    }

    private func open(_ pane: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
    }

    private func name(_ id: String) -> String {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)?.deletingPathExtension().lastPathComponent ?? id
    }

    private func add() {
        let p = NSOpenPanel()
        p.directoryURL = URL(fileURLWithPath: "/Applications")
        p.allowedContentTypes = [.application]
        guard p.runModal() == .OK, let url = p.url, let id = Bundle(url: url)?.bundleIdentifier, !settings.blocked.contains(id) else { return }
        settings.blocked.append(id)
    }
}

struct FeedbackSettings: View {
    @ObservedObject var settings: Settings
    let journal: Journal
    @State private var files: [String] = []
    @State private var chosen = Journal.master
    @State private var text = ""
    @State private var copied = false
    @State private var confirming = false
    private let timer = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    private var url: URL { journal.folder.appendingPathComponent(chosen) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Toggle("Save conversations", isOn: $settings.journal)
                Text("What you say, what Tandem does and how long it takes, saved on this Mac. To leave a note, say “feedback:” and what went wrong.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if files.isEmpty {
                Text("Nothing saved yet.").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Picker("Show", selection: $chosen) {
                    ForEach(files, id: \.self) { Text($0.replacingOccurrences(of: ".md", with: "")).tag($0) }
                }
                .fixedSize()
                LogText(text: text)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))
                HStack {
                    Button(copied ? "Copied" : "Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString((try? String(contentsOf: url, encoding: .utf8)) ?? text, forType: .string)
                        copied = true
                    }
                    Button("Open") { NSWorkspace.shared.open(url) }
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                    Spacer()
                    Button("Delete all…", role: .destructive) { confirming = true }
                }
            }
        }
        .padding(20)
        .onAppear(perform: load)
        .onChange(of: chosen) { copied = false; load() }
        .onReceive(timer) { _ in load() }
        .confirmationDialog("Delete every saved conversation?", isPresented: $confirming) {
            Button("Delete all", role: .destructive) { journal.clear(); load() }
        } message: { Text("This can’t be undone.") }
    }

    private func load() {
        files = journal.files()
        if !files.contains(chosen) { chosen = Journal.master }
        let now = journal.read(chosen)
        if now != text { text = now; copied = false }
    }
}

/// Selectable text that opens at the newest line and stays quick with a long log.
private struct LogText: NSViewRepresentable {
    let text: String

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        if let view = scroll.documentView as? NSTextView {
            view.isEditable = false
            view.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
            view.textColor = .labelColor
            view.textContainerInset = NSSize(width: 6, height: 8)
            view.setAccessibilityLabel("Saved conversations")
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTextView, view.string != text else { return }
        let atEnd = view.string.isEmpty || view.visibleRect.maxY >= view.bounds.maxY - 30
        view.string = text
        if atEnd { DispatchQueue.main.async { view.scrollToEndOfDocument(nil) } }
    }
}
