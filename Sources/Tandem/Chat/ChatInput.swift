import AppKit
import SwiftUI
import TandemCore
import UniformTypeIdentifiers

/// What is being written in one chat, kept while another one is looked at.
struct Draft {
    var text = ""
    var files: [Attachment] = []
    /// The earlier message that this one will replace.
    var editing: UUID?
}

/// Messages waiting for their turn, stacked on the message box.
struct Waiting: View {
    @ObservedObject var model: ChatModel
    let messages: [Chat.Message]
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        VStack(spacing: 4) {
            ForEach(messages) { m in
                Row(message: m, held: model.reply == nil, send: { model.sendNow(m.id) }, edit: { model.editWaiting(m.id) }, remove: { model.removeWaiting(m.id) })
                    .transition(still ? .opacity : .scale(scale: 0.5, anchor: .bottomTrailing).combined(with: .opacity))
            }
        }
        .animation(still ? nil : .spring(duration: 0.36, bounce: 0.2), value: messages.map(\.id))
    }

    private struct Row: View {
        let message: Chat.Message
        /// Nothing is being answered, so it goes only when asked to.
        let held: Bool
        let send: () -> Void, edit: () -> Void, remove: () -> Void
        var body: some View {
            HStack(spacing: 6) {
                Image(systemName: held ? "pause.fill" : "drop.fill").font(.system(size: 9)).foregroundStyle(held ? Look.quiet : Look.accent).accessibilityHidden(true)
                Text(message.text.isEmpty ? (message.files ?? []).map(\.name).joined(separator: ", ") : message.text.replacingOccurrences(of: "\n", with: " "))
                    .font(Look.words(14)).foregroundStyle(Look.text).lineLimit(1)
                if !message.text.isEmpty, let f = message.files, !f.isEmpty { Image(systemName: "paperclip").font(.system(size: 10)).foregroundStyle(Look.quiet) }
                Spacer(minLength: 6)
                Button(held ? "Send" : "Send now", action: send).buttonStyle(QuietButton()).help(held ? "Sends it" : "Stops the answer and sends this")
                Button(action: edit) { Image(systemName: "pencil").font(.system(size: 11)) }.buttonStyle(QuietButton()).help("Edit").accessibilityLabel("Edit waiting message")
                Button(action: remove) { Image(systemName: "xmark").font(.system(size: 10, weight: .medium)) }.buttonStyle(QuietButton()).help("Remove").accessibilityLabel("Remove waiting message")
            }
            .padding(.leading, 14).padding(.trailing, 6).frame(height: 34).background(Look.said, in: Capsule())
            .accessibilityElement(children: .contain).accessibilityLabel(held ? "Held message" : "Waiting message")
        }
    }
}

/// Pictures and documents, as small cards.
struct Files: View {
    let files: [Attachment]
    let store: ChatStore
    var remove: ((Attachment) -> Void)?
    var body: some View {
        Flow(spacing: 6) { ForEach(files) { a in FileCard(file: a, store: store, remove: remove.map { r in { r(a) } }) } }
    }
}

private struct FileCard: View {
    let file: Attachment
    let store: ChatStore
    let remove: (() -> Void)?
    @State private var picture: NSImage?
    var body: some View {
        Group {
            if file.kind == .picture {
                ZStack {
                    Look.wash
                    if let picture { Image(nsImage: picture).resizable().aspectRatio(contentMode: .fill) }
                }.frame(width: 64, height: 64)
            } else {
                HStack(spacing: 7) {
                    Image(systemName: "doc.text").font(.system(size: 13)).foregroundStyle(Look.quiet)
                    Text(file.name).font(.system(size: 12.5)).foregroundStyle(Look.text).lineLimit(1).truncationMode(.middle).frame(maxWidth: 170)
                }.padding(.leading, 10).padding(.trailing, remove == nil ? 12 : 28).frame(height: 36).background(Look.pill)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Look.line))
        .overlay(alignment: file.kind == .picture ? .topTrailing : .trailing) {
            if let remove {
                Button(action: remove) {
                    Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(Look.surface).frame(width: 17, height: 17).background(Look.text.opacity(0.8), in: Circle()).padding(4).contentShape(Circle())
                }.buttonStyle(.plain).help("Remove").accessibilityLabel("Remove \(file.name)")
            }
        }
        .help(file.name).accessibilityElement(children: .contain).accessibilityLabel(file.name)
        .task(id: file.id) {
            guard file.kind == .picture else { return }
            let store = store, file = file
            let data = await Task.detached { store.data(file) }.value
            picture = data.flatMap(NSImage.init(data:))
        }
    }
}

/// Puts things side by side, and on a new line when there is no more room.
struct Flow: SwiftUI.Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let all = places(proposal.width ?? .infinity, subviews)
        return CGSize(width: all.map(\.maxX).max() ?? 0, height: all.map(\.maxY).max() ?? 0)
    }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (v, r) in zip(subviews, places(b.width, subviews)) { v.place(at: CGPoint(x: b.minX + r.minX, y: b.minY + r.minY), proposal: ProposedViewSize(r.size)) }
    }
    private func places(_ width: CGFloat, _ views: Subviews) -> [CGRect] {
        var out: [CGRect] = [], x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        for v in views {
            let s = v.sizeThatFits(.unspecified)
            if x > 0, x + s.width > width { x = 0; y += row + spacing; row = 0 }
            out.append(CGRect(origin: CGPoint(x: x, y: y), size: s))
            x += s.width + spacing
            row = max(row, s.height)
        }
        return out
    }
}

/// Takes files and pictures dropped anywhere on the chat.
struct Catches: ViewModifier {
    let model: ChatModel
    @State private var over = false
    func body(content: Content) -> some View {
        content.overlay {
            if over {
                RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Look.accent.opacity(0.08))
                    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Look.accent, lineWidth: 2))
                    .overlay(Text("Drop to attach").font(Look.words(20)).foregroundStyle(Look.text).padding(.horizontal, 20).padding(.vertical, 10).background(Look.raised, in: Capsule()))
                    .padding(10).allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL, .image], isTargeted: $over) { all in
            for p in all {
                if p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                    _ = p.loadObject(ofClass: URL.self) { url, _ in if let url { Task { @MainActor in model.attach([url]) } } }
                } else {
                    _ = p.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { d, _ in if let d { Task { @MainActor in model.attach(picture: d) } } }
                }
            }
            return true
        }
    }
}

/// Click to talk, click again to stop. The words land in the message, to read before sending.
struct MicButton: View {
    @ObservedObject var voice: Voice
    let model: ChatModel
    var body: some View {
        let on = voice.listening && voice.forChat
        Button { model.talk(voice) } label: {
            ZStack {
                if on { Circle().fill(Look.accent.opacity(0.2)).frame(width: 28, height: 28).scaleEffect(0.8 + CGFloat(min(1, voice.level * 2)) * 0.5).animation(.easeOut(duration: 0.12), value: voice.level) }
                Image(systemName: on ? "mic.fill" : "mic").font(.system(size: 13)).foregroundStyle(on ? Look.accent : Look.quiet)
            }
        }
        .buttonStyle(RoundButton(solid: false, bare: true)).help(on ? "Stop listening" : "Speak your message").accessibilityLabel(on ? "Stop listening" : "Speak")
        .onChange(of: voice.problem) { if voice.forChat, let p = voice.problem { model.problem = p } }
    }
}

extension ChatModel {
    /// Starts taking down what is said, or finishes if it already is.
    func talk(_ voice: Voice) {
        if voice.listening, voice.forChat { voice.release(); return }
        let before = draft.isEmpty || draft.last?.isWhitespace == true ? draft : draft + " ", place = selected
        problem = nil
        hush = { [weak voice] in if let voice, voice.forChat { voice.stop() } }
        Task {
            await voice.dictate { [weak self] words in if let self, self.selected == place { self.draft = before + words } }
            if !voice.listening, let p = voice.problem { problem = p }
        }
    }

    func chooseFiles() {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true
        p.canChooseFiles = true
        p.prompt = "Attach"
        p.message = "Attached files are sent to the model you choose."
        if p.runModal() == .OK { attach(p.urls) }
    }

    func copyChat(_ c: Chat) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(c.markdown, forType: .string)
    }

    func export(_ c: Chat) {
        let p = NSSavePanel()
        p.nameFieldStringValue = c.title.components(separatedBy: CharacterSet(charactersIn: "/:\\")).joined(separator: "-") + ".md"
        guard p.runModal() == .OK, let url = p.url else { return }
        do { try Data(c.markdown.utf8).write(to: url, options: .atomic) } catch { problem = "The chat could not be saved there. \(error.localizedDescription)" }
    }
}
