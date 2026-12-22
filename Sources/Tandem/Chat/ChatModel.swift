import SwiftUI
import TandemCore

/// A reply while it arrives, and the work it does on the way. Only the view that shows it watches it, so the rest of the
/// window is left alone.
@MainActor
final class LiveReply: ObservableObject {
    struct Ask { let step: UUID; let question: String; var always: String? }
    let id = UUID()
    let born = Date()
    /// Everything before the words now arriving.
    @Published var parts: [Chat.Part] = []
    /// What has been written out so far. Runs a little behind what has arrived, so words flow in instead of landing in lumps.
    @Published private(set) var shown = ""
    /// Something only the user can decide.
    @Published private(set) var ask: Ask?
    /// Everything is written. The drop bursts.
    @Published var finished: Date?
    private(set) var full = ""
    private(set) var stopped = false
    /// Set once the model has been given the message.
    var asked = false
    var changes: [Workspace.Change] = []
    private var characters: [Character] = []
    private var count = 0
    private var writing: Task<Void, Never>?
    private var decision: CheckedContinuation<Bool, Never>?
    var command: Task<Spawn.Result, Error>?
    /// Searches and pages on their way.
    var lookups: [UUID: () -> Void] = [:]

    func add(_ piece: String) {
        full += piece
        characters += Array(piece)
        guard writing == nil else { return }
        writing = Task {
            while !Task.isCancelled, count < characters.count {
                // Faster the further behind it is.
                count = min(characters.count, count + max(2, (characters.count - count) / 9))
                shown = String(characters.prefix(count))
                try? await Task.sleep(for: .milliseconds(24))
            }
            writing = nil
        }
    }

    /// Lets the last words flow out, but not for long.
    func settle(_ limit: Double) async {
        let end = Date().addingTimeInterval(limit)
        while writing != nil, Date() < end { try? await Task.sleep(for: .milliseconds(20)) }
        writing?.cancel()
        writing = nil
        shown = full
    }

    /// The words that arrived become part of the reply, and the next ones start afresh.
    func turn(_ new: [Chat.Part]) {
        parts += new
        full = ""; characters = []; count = 0; shown = ""
    }

    func change(_ step: UUID, _ edit: (inout Step) -> Void) {
        guard let i = parts.firstIndex(where: { $0.step?.id == step }), var s = parts[i].step else { return }
        edit(&s)
        parts[i].step = s
    }

    func question(_ a: Ask) async -> Bool {
        if stopped { return false }
        change(a.step) { $0.state = .asking }
        ask = a
        let yes = await withCheckedContinuation { decision = $0 }
        ask = nil
        return yes
    }

    func decide(_ yes: Bool) { let d = decision; decision = nil; d?.resume(returning: yes) }

    func stop() { stopped = true; command?.cancel(); lookups.values.forEach { $0() }; decide(false) }

    /// Development only, for pictures.
    func preview(_ text: String, ask a: Ask? = nil) { full = text; shown = text; ask = a }
}

/// The chats, and the model behind each one that is in use.
@MainActor
final class ChatModel: ObservableObject {
    private struct Session { let provider: any ModelProvider; let config: ProviderConfig; let system: String; let ready: Task<Void, Error> }

    @Published private(set) var chats: [Chat] = []
    @Published private(set) var selected: UUID?
    @Published private(set) var live: [UUID: LiveReply] = [:]
    /// Chats with a question waiting.
    @Published private(set) var asking: Set<UUID> = []
    /// The message just sent, which is the only one that pours in.
    @Published private(set) var fresh: UUID?
    @Published var draft = ""
    @Published private(set) var files: [Attachment] = []
    /// The earlier message being written again.
    @Published private(set) var editing: UUID?
    /// Chats with an answer that has not been seen.
    @Published private(set) var unseen: Set<UUID> = []
    /// Goes up when the list of chats should be searched.
    @Published var searchRequest = 0
    private var drafts: [UUID?: Draft] = [:]
    /// To go next, whatever happened to the answer before it.
    private var hurried: UUID?
    /// Gets something done in other apps, and says how it went. Nil where there is nobody to do it.
    var onMac: ((String) async -> String)?
    var stopMac: () -> Void = {}
    /// Stops taking down what is said, once the message has gone.
    var hush: () -> Void = {}
    /// Something in a chat wants a look.
    var onNews: () -> Void = {}
    /// Whether the chat is what the user is looking at.
    var inFront: () -> Bool = { true }
    @Published var problem: String?
    @Published private(set) var focusRequest = 0
    /// A folder chosen before the first message.
    @Published private var nextFolder: String?
    /// Goes up whenever files may have changed.
    @Published private(set) var touched = 0
    /// What can be put back, by the reply that changed it. Kept until Tandem quits.
    @Published private(set) var undoable: [UUID: [Workspace.Change]] = [:]
    let settings: Settings
    let store: ChatStore
    private var sessions: [UUID: Session] = [:]
    /// Commands the user said yes to for the whole of a chat.
    private var allowed: [UUID: Set<String>] = [:]
    /// Ready for a chat that has not been started, so its first answer is as quick as the rest.
    private var spare: Session?
    /// Whether anyone can see words flow in.
    var visible = false
    private static let rounds = 40

    init(settings: Settings, store: ChatStore = ChatStore(folder: ChatStore.standard)) {
        self.settings = settings
        self.store = store
        chats = store.load()
    }

    var chat: Chat? { chats.first { $0.id == selected } }
    var reply: LiveReply? { selected.flatMap { live[$0] } }
    var folder: String? { chat == nil ? nextFolder : chat?.folder }
    var modelName: String {
        let m = settings.model.isEmpty ? settings.defaultModelName : settings.model
        return m.isEmpty ? settings.provider.title : ["haiku": "Haiku", "sonnet": "Sonnet", "opus": "Opus"][m] ?? m
    }
    /// Folders used before, latest first.
    var recentFolders: [String] {
        var seen = Set<String>()
        return Array(chats.sorted { $0.updated > $1.updated }.compactMap(\.folder).filter { seen.insert($0).inserted && FileManager.default.fileExists(atPath: $0) }.prefix(6))
    }

    /// Puts away what was being written here, and takes out what was being written there.
    private func turn(to id: UUID?) {
        drafts[selected] = draft.isEmpty && files.isEmpty ? nil : Draft(text: draft, files: files, editing: editing)
        selected = id
        let d = drafts.removeValue(forKey: id) ?? Draft()
        draft = d.text
        files = d.files
        editing = d.editing
        if let id { unseen.remove(id) }
    }

    func new() {
        if selected != nil { turn(to: nil) }
        nextFolder = nil
        fresh = nil
        problem = nil
        tidy()
        focusRequest += 1
        warm()
    }

    func select(_ id: UUID) {
        guard id != selected else { return }
        turn(to: id)
        fresh = nil
        problem = nil
        tidy()
        focusRequest += 1
    }

    func rename(_ id: UUID, _ title: String) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        change(id) { $0.title = t }
    }

    func delete(_ id: UUID) {
        let gone = chats.first { $0.id == id }
        do { try store.delete(id) } catch {
            problem = "That chat could not be deleted. \(error.localizedDescription)"
            return
        }
        live[id]?.stop()
        live[id] = nil
        asking.remove(id)
        unseen.remove(id)
        for m in (gone?.messages ?? []) + (gone?.waiting ?? []) { m.files?.forEach(store.forget) }
        if selected == id { files.forEach(store.forget); draft = ""; files = []; editing = nil } else { drafts.removeValue(forKey: id)?.files.forEach(store.forget) }
        drop(id)
        chats.removeAll { $0.id == id }
        if selected == id { new(); drafts[id] = nil }
    }

    /// Opens a folder by hand. Nil closes it.
    func open(folder path: String?) {
        problem = nil
        do {
            let real = try path.map { try Workspace($0).root.path }
            if let id = selected { change(id) { $0.folder = real }; if live[id] == nil { drop(id) } } else { nextFolder = real }
            touched += 1
            focusRequest += 1
        } catch { problem = error.localizedDescription }
    }

    func setEditsFreely(_ on: Bool) {
        guard let id = selected else { nextEdits = on; objectWillChange.send(); return }
        change(id) { $0.editsFreely = on }
    }
    private var nextEdits = false
    var editsFreely: Bool { chat == nil ? nextEdits : chat?.editsFreely ?? false }

    // MARK: Talking

    func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !files.isEmpty else { return }
        hush()
        var message = Chat.Message(role: .user, text: text)
        message.files = files.isEmpty ? nil : files
        if reply != nil {
            // It has its hands full. This goes as soon as it is done.
            guard let id = selected, editing == nil else { return }
            change(id) { $0.waiting = ($0.waiting ?? []) + [message] }
            draft = ""
            files = []
            return
        }
        let replaced = editing
        draft = ""
        files = []
        editing = nil
        problem = nil
        var id = selected ?? UUID()
        if chat == nil {
            var c = Chat()
            c.title = Chat.title(for: text.isEmpty ? message.files?.first?.name ?? "" : text)
            c.folder = nextFolder
            c.editsFreely = nextEdits ? true : nil
            nextFolder = nil
            nextEdits = false
            id = c.id
            chats.insert(c, at: 0)
            if let spare { sessions[id] = spare; self.spare = nil }
        }
        if let replaced, let i = chat?.messages.firstIndex(where: { $0.id == replaced }), let old = chat?.messages[i...] {
            let still = Set((message.files ?? []).map(\.id))
            for m in old { m.files?.filter { !still.contains($0.id) }.forEach(store.forget); undoable[m.id] = nil }
            change(id) { $0.messages.removeSubrange(i...) }
            drop(id)
        }
        selected = id
        say(message, id)
    }

    private func say(_ m: Chat.Message, _ id: UUID) {
        fresh = m.id
        change(id) { $0.messages.append(m); $0.updated = Date() }
        answer(id)
    }

    // MARK: Waiting messages

    /// The next one goes once an answer ended well. After a stop or a problem they are held, because they may no longer fit.
    private func next(_ id: UUID, well: Bool) {
        guard live[id] == nil, let all = chats.first(where: { $0.id == id })?.waiting, let first = all.first else { return }
        guard well || hurried == first.id else { return }
        hurried = nil
        change(id) { $0.waiting = all.count == 1 ? nil : Array(all.dropFirst()) }
        say(first, id)
    }

    func sendNow(_ message: UUID) {
        guard let id = selected, var all = chat?.waiting, let i = all.firstIndex(where: { $0.id == message }) else { return }
        all.insert(all.remove(at: i), at: 0)
        change(id) { $0.waiting = all }
        problem = nil
        hurried = message
        if live[id] == nil { next(id, well: true) } else { stop() }
    }

    func removeWaiting(_ message: UUID) { take(message)?.files?.forEach(store.forget) }

    func editWaiting(_ message: UUID) {
        guard let m = take(message) else { return }
        draft = draft.isEmpty ? m.text : m.text + "\n" + draft
        files = (m.files ?? []) + files
        focusRequest += 1
    }

    private func take(_ message: UUID) -> Chat.Message? {
        guard let id = selected, let m = chat?.waiting?.first(where: { $0.id == message }) else { return nil }
        change(id) { c in
            c.waiting?.removeAll { $0.id == message }
            if c.waiting?.isEmpty == true { c.waiting = nil }
        }
        return m
    }

    // MARK: Writing again

    /// Takes an earlier message back into the box. Sending it replaces that message and all that came after.
    func edit(_ message: UUID) {
        guard reply == nil, let m = chat?.messages.first(where: { $0.id == message }), m.role == .user else { return }
        if editing == nil { files.forEach(store.forget) }
        draft = m.text
        files = m.files ?? []
        editing = message
        focusRequest += 1
    }

    func editLast() {
        if let m = chat?.waiting?.last { editWaiting(m.id) } else if let m = chat?.messages.last(where: { $0.role == .user }) { edit(m.id) }
    }

    func cancelEditing() {
        guard let e = editing else { return }
        let before = Set((chat?.messages.first { $0.id == e }?.files ?? []).map(\.id))
        files.filter { !before.contains($0.id) }.forEach(store.forget)
        editing = nil
        draft = ""
        files = []
    }

    // MARK: Attaching

    func attach(_ urls: [URL]) {
        problem = nil
        for u in urls {
            var folder: ObjCBool = false
            if FileManager.default.fileExists(atPath: u.path, isDirectory: &folder), folder.boolValue { open(folder: u.path); continue }
            Task {
                do {
                    let (a, d) = try await Task.detached { try Attachment.read(u) }.value
                    add(a, d)
                } catch { problem = error.localizedDescription }
            }
        }
    }

    func attach(picture data: Data) {
        Task {
            let small = await Task.detached { NSImage(data: data).flatMap(Attachment.picture) }.value
            if let small { add(Attachment(name: "Picture", kind: .picture), small) } else { problem = "That picture could not be opened." }
        }
    }

    private func add(_ a: Attachment, _ d: Data) {
        guard files.count < 10 else { problem = "Ten files at a time is the most that can be attached."; return }
        do { try store.keep(a, d); files.append(a); focusRequest += 1 } catch { problem = "\(a.name) could not be attached. \(error.localizedDescription)" }
    }

    func detach(_ a: Attachment) {
        files.removeAll { $0.id == a.id }
        // The message being edited still has it until the new one is sent.
        if editing == nil { store.forget(a) }
    }

    // MARK: Keeping order

    func pin(_ id: UUID) { change(id) { $0.pinned = $0.pinned == true ? nil : true } }

    /// The chat above or below this one in the list.
    func step(_ by: Int) {
        let all = Chat.grouped(chats).flatMap(\.chats)
        guard !all.isEmpty else { return }
        guard let i = all.firstIndex(where: { $0.id == selected }) else { return select(all[0].id) }
        select(all[min(all.count - 1, max(0, i + by))].id)
    }

    func saw() { if let selected { unseen.remove(selected) } }

    /// Asks again for the last answer, from a clean start.
    func retry() {
        guard let id = selected, live[id] == nil, let c = chat, let last = c.messages.last else { return }
        if editing != nil { cancelEditing() }
        problem = nil
        fresh = nil
        if last.role == .assistant { change(id) { $0.messages.removeLast() } }
        drop(id)
        answer(id)
    }

    func stop() {
        guard let id = selected, let r = live[id], !r.stopped else { return }
        r.stop()
        if let s = sessions[id] { Task { await s.provider.cancel() } }
    }

    /// Yes or no to what is being asked. `always` stops it from being asked again in this chat.
    func decide(_ yes: Bool, always: Bool = false) {
        guard let id = selected, let r = live[id], let ask = r.ask else { return }
        if yes, always, let step = r.parts.first(where: { $0.step?.id == ask.step })?.step {
            if step.kind == .page { allowed[id, default: []].insert("site " + Web.host(step.about)) } else if step.kind == .run { allowed[id, default: []].insert(step.about) } else { change(id) { $0.editsFreely = true } }
        }
        r.decide(yes)
    }

    func undo(_ message: UUID) {
        guard let changes = undoable.removeValue(forKey: message) else { return }
        let left = Workspace.undo(changes)
        problem = left.isEmpty ? nil : "Left as they are, because they changed since: \(left.joined(separator: ", "))."
        if let id = selected {
            change(id) { c in if let i = c.messages.firstIndex(where: { $0.id == message }) { c.messages[i].undone = true } }
            drop(id)
        }
        touched += 1
    }

    private func answer(_ id: UUID) {
        guard let c = chats.first(where: { $0.id == id }), let last = c.messages.last, last.role == .user else { return }
        let r = LiveReply(), name = modelName, earlier = Array(c.messages.dropLast())
        live[id] = r
        Task {
            var problem: String?
            do { try await converse(id, r, last, earlier) } catch { if !r.stopped { problem = error.localizedDescription } }
            guard live[id] === r else { return }
            await r.settle(visible && selected == id && !r.stopped ? 1.2 : 0)
            guard live[id] === r else { return }
            var words = Self.words(r.full)
            // Once something was looked up, only pages that came back or that the user named may be linked to.
            if r.parts.contains(where: { $0.step?.links != nil }) {
                let said = chats.first { $0.id == id }?.messages ?? []
                let known = (r.parts + said.flatMap { $0.parts ?? [] }).flatMap { $0.step?.links ?? [] }.map(\.url) + said.filter { $0.role == .user }.flatMap { Web.addresses(in: $0.text) }
                words = Web.withoutInvented(words, known: known)
            }
            if !words.isEmpty { r.turn([Chat.Part(text: words)]) }
            for p in r.parts { if let s = p.step, [.waiting, .running, .asking].contains(s.state) { r.change(s.id) { $0.state = .failed; $0.output = "Stopped." } } }
            if r.parts.isEmpty, problem == nil, !r.stopped { problem = "The model sent back nothing." }
            // What the model remembers no longer matches the chat, so next time it is told afresh.
            if problem != nil || r.stopped { drop(id) }
            if visible, selected == id {
                r.finished = Date()
                try? await Task.sleep(for: .milliseconds(420))
                guard live[id] === r else { return }
            }
            live[id] = nil
            var m = Chat.Message(role: .assistant, text: r.parts.compactMap(\.text).joined(separator: "\n\n"), model: name, problem: problem, stopped: r.stopped ? true : nil)
            if r.parts.contains(where: { $0.step != nil }) { m.parts = r.parts }
            if !r.changes.isEmpty { undoable[m.id] = Self.merged(r.changes) }
            change(id) { $0.messages.append(m); $0.updated = Date() }
            touched += 1
            next(id, well: problem == nil && !r.stopped)
            tidy()
            if live[id] == nil, !r.stopped, !(selected == id && inFront()) { unseen.insert(id); onNews() }
        }
    }

    /// A reply with its guesses left out, as it is told again to a model that was not there.
    private static func spoken(_ all: [Deed.Piece]) -> String {
        all.compactMap { p in
            switch p {
            case .words(let t): return t
            case .deed(let d): let s = Step(d); return "[\(s.kind.rawValue): \(s.about)]"
            case .unfinished: return nil
            }
        }.joined(separator: "\n")
    }

    /// The words of a reply, without the actions in it.
    private static func words(_ s: String) -> String {
        Deed.split(s).compactMap { if case .words(let t) = $0 { return t } else { return nil } }.joined(separator: "\n\n")
    }

    /// One change for each file: how it was at first, and how it is now.
    private static func merged(_ all: [Workspace.Change]) -> [Workspace.Change] {
        var out: [Workspace.Change] = []
        for c in all { if let i = out.firstIndex(where: { $0.file == c.file }) { out[i].after = c.after } else { out.append(c) } }
        return out.filter { $0.before != $0.after }
    }

    // MARK: Working

    /// Lets the model talk, does what it asks for, tells it what happened, and goes on until it has nothing more to do.
    private func converse(_ id: UUID, _ r: LiveReply, _ message: Chat.Message, _ before: [Chat.Message]) async throws {
        let store = store
        let (said, pictures, earlier, shown) = await Task.detached { Self.unpacked(message, before, store) }.value
        /// Everything since the user’s message, in case a model has to be told again.
        var story: [String] = [], next = said, failures = 0
        for round in 0..<Self.rounds {
            let (session, new) = open(id)
            try await session.ready.value
            let forgotten = await session.provider.takeForgotten()
            if r.stopped { return }
            var seen = shown
            if !(shown + pictures).isEmpty, !(await ModelCatalog.seesImages(session.config)) {
                guard pictures.isEmpty else { throw ProviderError("This model can’t see pictures. Choose another one under the message box, then try again.") }
                seen = []
            }
            let limit = session.config.kind.isLocal ? 12_000 : 60_000
            var whole = Chat.request(said, after: earlier, folder: place(id), limit: limit)
            if !story.isEmpty { whole += "\n\nSince then:\n\n" + String(story.joined(separator: "\n\n").suffix(limit * 2)) + "\n\nCarry on from there." }
            let joining = new || forgotten
            let images: [Data] = joining ? seen + pictures : round == 0 ? pictures : []
            let stream = try await session.provider.stream(Turn(text: joining ? whole : next, images: images, fullText: whole))
            r.asked = true
            if r.stopped { await session.provider.cancel() }
            for try await piece in stream where !r.stopped { r.add(piece) }
            if r.stopped { return }
            let pieces = Deed.withoutGuesses(Deed.split(r.full)), reply = pieces.count == Deed.split(r.full).count ? r.full : Self.spoken(pieces)
            var cut = false, deeds: [(Deed, UUID)] = [], parts: [Chat.Part] = []
            for p in pieces {
                switch p {
                case .words(let t): parts.append(Chat.Part(text: t))
                case .deed(let d): let s = Step(d); deeds.append((d, s.id)); parts.append(Chat.Part(step: s))
                case .unfinished: cut = true
                }
            }
            if deeds.isEmpty, !cut { return }
            await r.settle(visible && selected == id ? 0.6 : 0)
            r.turn(parts)
            story.append("You: " + reply)
            var results: [String] = []
            var at = 0
            while at < deeds.count {
                if r.stopped { return }
                // Looking things up takes a while and nothing depends on the order, so it is done all at once.
                let together = deeds[at...].prefix { looksUp($0.0, r, id) }
                if together.count > 1 {
                    let jobs = together.map { d, step in Task { await carryOut(d, step, r, id) } }
                    for j in jobs { results.append(await j.value) }
                    at += jobs.count
                    continue
                }
                let (d, step) = deeds[at]
                at += 1
                let before = chats.first { $0.id == id }?.folder
                results.append(await carryOut(d, step, r, id))
                // The rest was meant for the folder that has only now been opened.
                if before != chats.first(where: { $0.id == id })?.folder { drop(id) }
            }
            if r.stopped { return }
            if cut { results.append("One action was not complete, so it was not done. Write it again, in smaller pieces if it is long.") }
            failures = r.parts.suffix(parts.count).contains { $0.step?.state == .done } ? 0 : failures + 1
            if failures == 6 { throw ProviderError("It kept trying things that did not work, so it was stopped. Tell it what to do differently.") }
            next = "Tandem carried out your actions. This is what really came back, and it replaces anything you guessed:\n\n" + results.joined(separator: "\n\n")
            story.append(next)
            if round == Self.rounds - 1 { throw ProviderError("Stopped after \(Self.rounds) rounds of work. Say “carry on” to go further.") }
        }
    }

    /// What was said with its documents written out, and the pictures that a model joining now should still be shown.
    private nonisolated static func unpacked(_ m: Chat.Message, _ before: [Chat.Message], _ store: ChatStore) -> (String, [Data], [Chat.Message], [Data]) {
        let now = store.whole(m)
        var earlier = before, shown: [Data] = []
        for i in earlier.indices.reversed() where earlier[i].files != nil {
            let w = store.whole(earlier[i])
            earlier[i].text = w.text + (w.pictures.isEmpty ? "" : "\n[Pictures came with this message.]")
            if shown.count + w.pictures.count <= 6 { shown = w.pictures + shown }
        }
        return (now.text, now.pictures, earlier, shown)
    }

    private func place(_ id: UUID) -> String? {
        chats.first { $0.id == id }?.folder.flatMap { try? Workspace($0).introduction() }
    }

    /// Whether this can be done without asking, next to others like it.
    private func looksUp(_ d: Deed, _ r: LiveReply, _ id: UUID) -> Bool {
        switch d {
        case .web: return true
        case .page(let u): return knows(u, r, id)
        default: return false
        }
    }

    /// An address the user wrote or a search found. One that a model made up could carry something private with it, so that is asked about.
    private func knows(_ url: String, _ r: LiveReply, _ id: UUID) -> Bool {
        if allowed[id]?.contains("site " + Web.host(url)) == true { return true }
        let page = Web.plain(url), messages = chats.first { $0.id == id }?.messages ?? []
        func among(_ parts: [Chat.Part]) -> Bool { parts.contains { $0.step?.links?.contains { Web.plain($0.url) == page } == true } }
        return among(r.parts) || messages.contains { m in among(m.parts ?? []) || m.role == .user && Web.addresses(in: m.text).contains { Web.plain($0) == page } }
    }

    /// Runs something that Stop has to be able to end.
    private func lookUp<T: Sendable>(_ step: UUID, _ r: LiveReply, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
        let job = Task.detached { try await work() }
        r.lookups[step] = { job.cancel() }
        defer { r.lookups[step] = nil }
        return try await job.value
    }

    /// Does one thing, asking first where it matters. Returns what the model is told.
    private func carryOut(_ d: Deed, _ step: UUID, _ r: LiveReply, _ id: UUID) async -> String {
        guard let about = r.parts.first(where: { $0.step?.id == step })?.step else { return "" }
        let what = "[\(about.kind.rawValue): \(about.about)]\n"
        func permit(_ question: String, always: String? = nil) async -> Bool {
            asking.insert(id)
            if !(selected == id && inFront()) { onNews() }
            defer { asking.remove(id) }
            return await r.question(.init(step: step, question: question, always: always))
        }
        func refused() -> String { r.change(step) { $0.state = .denied }; return what + "The user said no. Do not try it another way. Ask what they would like instead." }
        do {
            if case .folder(let name, let new) = d {
                let path = try await choose(name, new)
                let short = NSString(string: path).abbreviatingWithTildeInPath
                r.change(step) { $0.about = short }
                if chats.first(where: { $0.id == id })?.folder == path { r.change(step) { $0.state = .done }; return what + "It is already open." }
                guard await permit(new ? "Make this folder and work in it?" : "Work in this folder? Its files can then be read and sent to \(modelName).") else { return refused() }
                if new { try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true) }
                let w = try Workspace(path)
                change(id) { $0.folder = w.root.path; $0.editsFreely = nil }
                r.change(step) { $0.state = .done }
                touched += 1
                return what + w.introduction()
            }
            if case .mac(let request) = d {
                guard let onMac else { throw ProviderError("Other apps cannot be used from here. Tell the user to ask the bar at the top of the screen.") }
                guard await permit("Do this on your Mac?") else { return refused() }
                r.change(step) { $0.state = .running }
                r.lookups[step] = { [weak self] in self?.stopMac() }
                defer { r.lookups[step] = nil }
                let out = await onMac(request)
                r.change(step) { $0.state = r.stopped ? .failed : .done; $0.output = out }
                return what + "What Tandem said when it finished:\n" + out
            }
            if case .web(let words) = d {
                guard settings.web else { throw ProviderError("The user has switched web search off. They can turn it on under the message box.") }
                r.change(step) { $0.state = .running }
                let config = settings.config()
                let found = try await lookUp(step, r) { try await Web.search(words, with: config) }
                r.change(step) { $0.state = .done; $0.links = found.links }
                return what + Web.told(found, limit: config.kind.isLocal ? 4_000 : 7_000)
            }
            if case .page(let url) = d {
                guard settings.web else { throw ProviderError("The user has switched the web off. They can turn it on under the message box.") }
                if !knows(url, r, id), !(await permit("Open this page?", always: "Yes, and don’t ask about \(Web.host(url)) again")) { return refused() }
                r.change(step) { $0.state = .running }
                let limit = settings.provider.isLocal ? 6_000 : 16_000
                let page = try await lookUp(step, r) { try await Web.read(url, limit: limit) }
                r.change(step) { $0.state = .done; $0.links = [Web.Link(title: page.title, url: url)] }
                return what + page.title + "\n\n" + page.text
            }
            guard let path = chats.first(where: { $0.id == id })?.folder else { throw ProviderError("No folder is open. Open one first.") }
            let w = try Workspace(path)
            r.change(step) { $0.state = .running }
            switch d {
            case .folder, .web, .page, .mac: return ""
            case .list(let p):
                let out = try await Task.detached { try w.list(p) }.value
                r.change(step) { $0.state = .done; $0.output = out }
                return what + out
            case .read(let p, let a, let b):
                if Workspace.isSecret(try w.locate(p).path), !(await permit("This file may hold passwords or keys. Send it to \(modelName)?")) { return refused() }
                let out = try await Task.detached { try w.read(p, from: a, to: b) }.value
                // The file is there to be opened. Keeping another copy of it with the chat helps nobody.
                r.change(step) { $0.state = .done }
                return what + out
            case .search(let t, let p):
                let out = try await Task.detached { try w.search(t, in: p) }.value
                r.change(step) { $0.state = .done; $0.output = out }
                return what + out
            case .edit, .write:
                let c = try await Task.detached { try w.plan(d) }.value
                let diff = await Task.detached { Diff.lines(c.before.map { String(decoding: $0, as: UTF8.self) } ?? "", String(decoding: c.after, as: UTF8.self)) }.value
                let secret = Workspace.isSecret(c.file.path)
                r.change(step) { $0.diff = secret ? nil : diff.lines; $0.added = diff.added; $0.removed = diff.removed }
                if secret || chats.first(where: { $0.id == id })?.editsFreely != true {
                    guard await permit(c.before == nil ? "Make this file?" : "Make this change?", always: secret ? nil : "Yes, and stop asking about files") else { return refused() }
                }
                try w.apply(c)
                r.changes.append(c)
                r.change(step) { $0.state = .done }
                touched += 1
                return what + "Done."
            case .run(let command):
                if !Commands.isHarmless(command), allowed[id]?.contains(command) != true {
                    guard await permit("Run this command?", always: "Yes, and don’t ask about this one again") else { return refused() }
                }
                r.change(step) { $0.state = .running }
                let job = Task { try await Spawn.shell(command, in: w.root.path) { text in
                    Task { @MainActor in r.change(step) { if $0.state == .running { $0.output = text } } }
                } }
                r.command = job
                let done = try await job.value
                r.command = nil
                let end = r.stopped ? "Stopped." : done.timedOut ? "Stopped after 3 minutes." : done.status == 0 ? "" : "It ended with status \(done.status)."
                let out = [done.output.trimmingCharacters(in: .newlines), end].filter { !$0.isEmpty }.joined(separator: "\n")
                r.change(step) { $0.state = done.status == 0 && !r.stopped ? .done : .failed; $0.output = out }
                touched += 1
                return what + (out.isEmpty ? "Done. It wrote nothing." : out)
            }
        } catch {
            r.change(step) { $0.state = .failed; $0.output = error.localizedDescription }
            return what + "It did not work: " + error.localizedDescription
        }
    }

    private func choose(_ name: String, _ new: Bool) async throws -> String {
        if new {
            let path = NSString(string: name).expandingTildeInPath, home = NSHomeDirectory() + "/"
            guard path.hasPrefix(home), !path.contains("/../"), !path.dropFirst(home.count).hasPrefix(".") else { throw ProviderError("Give the full path of the new folder, inside the user’s home folder.") }
            if FileManager.default.fileExists(atPath: path) { throw ProviderError("There is already something at \(name).") }
            return path
        }
        let found = await Task.detached { Workspace.find(name) }.value
        guard let first = found.first else { throw ProviderError("No folder called “\(name)” was found in the usual places. Ask the user where it is, or to choose it with the folder button.") }
        guard found.count == 1 else { throw ProviderError("There are several. Ask the user which one they mean:\n" + found.map { NSString(string: $0).abbreviatingWithTildeInPath }.joined(separator: "\n")) }
        return try Workspace(first).root.path
    }

    // MARK: Models

    /// The connection for this chat, and whether its model has yet to hear anything in it.
    private func open(_ id: UUID) -> (Session, Bool) {
        var config = settings.config()
        // Working on files is worth a little more thought than talking.
        if chats.first(where: { $0.id == id })?.folder != nil { config.effort = "medium" }
        let system = system
        if let s = sessions[id], s.config == config, s.system == system { return (s, told.insert(id).inserted) }
        drop(id)
        let s = start(config, system)
        sessions[id] = s
        told.insert(id)
        return (s, true)
    }
    private var told: Set<UUID> = []

    private var system: String { Chat.system(instructions: settings.instructions, memory: settings.memory, web: settings.web ? Deed.web(onlyWikipedia: Web.onlyWikipedia(settings.provider)) : nil, mac: onMac != nil) }

    private func start(_ config: ProviderConfig, _ system: String) -> Session {
        let p = config.make()
        return Session(provider: p, config: config, system: system, ready: Task { try await p.begin(system: system) })
    }

    func warm() {
        let config = settings.config(), system = system
        if let s = spare, s.config == config, s.system == system { return }
        if let s = spare { Task { await s.provider.shutdown() } }
        spare = start(config, system)
    }

    private func drop(_ id: UUID) {
        told.remove(id)
        if let s = sessions.removeValue(forKey: id) { Task { await s.provider.shutdown() } }
    }

    /// Only the open chat, and any still being answered, keep a model running.
    private func tidy() { for id in sessions.keys where id != selected && live[id] == nil { drop(id) } }

    /// The window was closed.
    func rest() {
        visible = false
        for id in sessions.keys where live[id] == nil { drop(id) }
        if let s = spare { Task { await s.provider.shutdown() }; spare = nil }
    }

    private func change(_ id: UUID, _ edit: (inout Chat) -> Void) {
        guard let i = chats.firstIndex(where: { $0.id == id }) else { return }
        edit(&chats[i])
        do { try store.save(chats[i]) } catch { problem = "This chat could not be saved. \(error.localizedDescription)" }
    }

    /// Development only, for pictures.
    func preview(_ all: [Chat], _ id: UUID?, live r: LiveReply? = nil, fresh f: UUID? = nil) {
        chats = all; selected = id; live = [:]; fresh = f; files = []; editing = nil; draft = ""
        if let id, let r { live[id] = r }
    }
}
