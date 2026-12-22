import AppKit
import SwiftUI
import TandemCore

extension Look {
    private static func pair(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? tone(dark) : tone(light) })
    }
    static let added = pair(0x4F6B2F, 0xA9C48A)
    static let removed = pair(0xA8341F, 0xF0917C)
    static let addedWash = pair(0xEAEEDD, 0x2B3122)
    static let removedWash = pair(0xF7E4DD, 0x3A2621)
}

// MARK: What was done

extension Step {
    var icon: String {
        switch kind {
        case .folder: return "folder"
        case .list: return "list.bullet"
        case .read: return "doc.text"
        case .search: return "magnifyingglass"
        case .edit: return "pencil"
        case .write: return "square.and.pencil"
        case .run: return "terminal"
        case .web: return "globe"
        case .page: return "doc.richtext"
        case .mac: return "cursorarrow"
        }
    }
    /// Said without the parts nobody reads.
    var said: String { kind == .page && state != .asking ? Web.plain(about) : about.replacingOccurrences(of: "\n", with: " ") }
    var isCode: Bool { kind != .web && kind != .mac }
    var verb: String {
        let now = [.waiting, .asking, .running].contains(state)
        switch kind {
        case .folder: return now ? "Open" : "Opened"
        case .list: return now ? "Looking in" : "Looked in"
        case .read: return now ? "Reading" : "Read"
        case .search: return now ? "Searching for" : "Searched for"
        case .edit: return state == .done ? "Edited" : state == .denied ? "Did not edit" : "Edit"
        case .write: return state == .done ? "Wrote" : state == .denied ? "Did not write" : "Write"
        case .run: return state == .running ? "Running" : state == .denied ? "Did not run" : now ? "Run" : "Ran"
        case .web: return now ? "Searching the web for" : state == .done ? "Searched the web for" : "Tried to search for"
        case .mac: return state == .denied ? "Did not do" : now ? state == .running ? "Doing" : "Do" : "Handed to your Mac:"
        case .page: return state == .asking ? "Open" : now ? "Reading" : state == .denied ? "Did not open" : state == .done ? "Read" : "Could not read"
        }
    }
}

/// One thing done, as a quiet line. Click it to see more.
struct StepRow: View {
    let step: Step
    var ask: LiveReply.Ask?
    /// Another step comes after it, so a thread of ink runs on to the next.
    var joined = false
    var decide: (Bool, Bool) -> Void = { _, _ in }
    @State private var open: Bool?
    private var hasMore: Bool { step.diff?.isEmpty == false || step.output?.isEmpty == false || step.kind == .web && step.links?.isEmpty == false }
    /// Changes and trouble show themselves. The rest waits to be asked for.
    private var opened: Bool { open ?? (ask != nil || step.state == .running || (step.diff?.count ?? 99) <= 16 || (step.state == .failed && [.run, .web, .page, .mac].contains(step.kind))) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { if hasMore { withAnimation(.spring(duration: 0.3, bounce: 0.1)) { open = !opened } } } label: { line }
                .buttonStyle(.plain).accessibilityHint(hasMore ? "Shows more" : "")
            if opened, hasMore { more.padding(.leading, ask == nil ? 26 : 0).modifier(Surfacing(on: ask != nil)) }
            if let ask { question(ask).modifier(Surfacing(on: true)) }
        }
        .padding(ask == nil ? 0 : 14)
        .background { if ask != nil { Swell(color: Look.raised) } }
        .background(alignment: .topLeading) {
            if joined, ask == nil { Capsule().fill(Look.quiet.opacity(0.35)).frame(width: 2).padding(.top, 19).padding(.bottom, -9).offset(x: 8) }
        }
    }

    private var line: some View {
        HStack(spacing: 8) {
            Group {
                if step.state == .running { Simmer(radius: 4) } else {
                    Image(systemName: step.state == .failed ? "exclamationmark.circle" : step.state == .denied ? "minus.circle" : step.icon)
                        .font(.system(size: 12)).foregroundStyle(step.state == .failed ? Look.problem : Look.quiet)
                }
            }.frame(width: 18, height: 18)
            Text(step.verb).font(.system(size: 13)).foregroundStyle(Look.quiet).fixedSize()
            Text(step.said).font(step.isCode ? .system(size: 12.5, design: .monospaced) : .system(size: 13)).foregroundStyle(Look.text).lineLimit(1).truncationMode(.middle)
            if step.added > 0 { Text("+\(step.added)").foregroundStyle(Look.added).modifier(Small()) }
            if step.removed > 0 { Text("−\(step.removed)").foregroundStyle(Look.removed).modifier(Small()) }
            if hasMore { Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Look.quiet).rotationEffect(.degrees(opened ? 90 : 0)) }
        }
        .contentShape(Rectangle())
    }
    private struct Small: ViewModifier { func body(content: Content) -> some View { content.font(.system(size: 12, design: .monospaced)).fixedSize() } }

    @ViewBuilder private var more: some View {
        if let d = step.diff, !d.isEmpty { DiffBox(lines: d, language: Syntax.language(of: step.about)) } else if step.output == nil, let l = step.links { found(l) } else if let o = step.output {
            let lines = o.split(separator: "\n", omittingEmptySubsequences: false), shown = step.state == .running ? lines.suffix(8) : lines.prefix(200)
            ScrollView([.horizontal, .vertical]) {
                Text(shown.joined(separator: "\n")).font(.system(size: 12, design: .monospaced)).lineSpacing(3).foregroundStyle(Look.text).textSelection(.enabled)
                    .fixedSize().padding(12)
            }
            .frame(height: min(220, CGFloat(shown.count) * 18 + 26)).frame(maxWidth: .infinity, alignment: .leading).modifier(Boxed())
        }
    }

    /// Pages a search came back with.
    private func found(_ links: [Web.Link]) -> some View {
        VStack(alignment: .leading, spacing: 1) { ForEach(links) { FoundRow(link: $0) } }.padding(5).frame(maxWidth: .infinity, alignment: .leading).modifier(Boxed())
    }

    private func question(_ a: LiveReply.Ask) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if [.run, .page, .mac].contains(step.kind), step.about.count > 60 || step.about.contains("\n") {
                // Nothing may be agreed to that cannot be read whole.
                Text(step.about).font(.system(size: 12.5, design: .monospaced)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading).modifier(Boxed())
            }
            Text(a.question).font(Look.words(16)).foregroundStyle(Look.text).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                Button("Go ahead") { decide(true, false) }.buttonStyle(PillButton(solid: true)).keyboardShortcut(.return, modifiers: .command).help("⌘Return")
                Button("Don’t") { decide(false, false) }.buttonStyle(PillButton(solid: false)).keyboardShortcut(.cancelAction).help("Esc")
                if let always = a.always { Button(always) { decide(true, true) }.buttonStyle(QuietButton()).padding(.leading, 4) }
            }
        }.padding(.leading, 2)
    }
}

private struct FoundRow: View {
    let link: Web.Link
    @State private var over = false
    @Environment(\.openURL) private var open
    var body: some View {
        Button { if let u = URL(string: link.url), ["http", "https"].contains(u.scheme ?? "") { open(u) } } label: {
            HStack(spacing: 10) {
                Text(link.title).foregroundStyle(Look.text).lineLimit(1)
                Spacer(minLength: 0)
                if link.title != link.host { Text(link.host).foregroundStyle(Look.quiet).lineLimit(1).fixedSize() }
            }
            .font(.system(size: 12.5)).padding(.horizontal, 9).frame(height: 27).background(over ? Look.wash : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous)).contentShape(Rectangle())
        }.buttonStyle(.plain).help(link.url).onHover { over = $0 }
    }
}

struct Boxed: ViewModifier {
    func body(content: Content) -> some View {
        content.background(Look.side, in: RoundedRectangle(cornerRadius: 12, style: .continuous)).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Look.line))
    }
}

/// A question fills out from a single drop.
struct Swell: View {
    let color: Color
    var born: Date?
    var corner: CGFloat = 18
    @State private var seen = Date()
    @Environment(\.accessibilityReduceMotion) private var still
    private static let life = 0.8
    var body: some View {
        GeometryReader { g in
            Clock(born: born ?? seen, life: Self.life, animate: !still) { t in
                let k = CGFloat(Wet.calm(t * 1.3)), m: CGFloat = 40, w = g.size.width, h = g.size.height
                if t >= Self.life || still {
                    RoundedRectangle(cornerRadius: corner, style: .circular).fill(color).overlay(RoundedRectangle(cornerRadius: corner, style: .circular).strokeBorder(Look.line))
                } else {
                    Liquid(parts: [.box(CGRect(x: m, y: m, width: max(36, w * k), height: max(36, h * min(1.04, k * 1.1))), corner),
                                   .drop(CGPoint(x: m + 18 + w * k * 0.5, y: m + h * k), 14 * (1 - CGFloat(Wet.ramp(t, 0.2, 0.6))))],
                           color: color, softness: 7 * (1 - Wet.ramp(t, 0.35, 0.75)) + 0.3)
                        .frame(width: w + m * 2, height: h + m * 2).offset(x: -m, y: -m)
                }
            }
        }
        .shadow(color: .black.opacity(0.07), radius: 10, y: 3).allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct DiffBox: View {
    let all: [String]
    let language: String
    init(lines: [String], language: String = "") { all = lines; self.language = language }
    /// An empty line at the end says nothing.
    private var lines: [String] { all.last.map { $0.trimmingCharacters(in: .whitespaces).isEmpty } == true ? Array(all.dropLast()) : all }
    @State private var width: CGFloat = 0
    var body: some View {
        ScrollView(.horizontal) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, l in
                    let mark = l.first ?? " "
                    HStack(spacing: 8) {
                        Text(mark == "@" ? "⋯" : mark == "-" ? "−" : String(mark)).foregroundStyle(mark == "+" ? Look.added : mark == "-" ? Look.removed : Look.quiet).frame(width: 10)
                        Text(mark == "@" ? " " : CodeText.styled(String(l.dropFirst()).replacingOccurrences(of: "\t", with: "    "), language)).foregroundStyle(Look.text)
                    }
                    .fixedSize().padding(.horizontal, 12).frame(minHeight: 19).frame(maxWidth: .infinity, alignment: .leading)
                    .background { Rectangle().fill(mark == "+" ? Look.addedWash : mark == "-" ? Look.removedWash : .clear) }
                }
            }
            .font(.system(size: 12, design: .monospaced)).textSelection(.enabled).padding(.vertical, 8).frame(minWidth: width, alignment: .leading)
        }
        .background(GeometryReader { g in Color.clear.onAppear { width = g.size.width }.onChange(of: g.size.width) { width = g.size.width } })
        .scrollIndicators(.never).modifier(Boxed())
    }
}

// MARK: The side

@MainActor
final class Side: ObservableObject {
    enum Tab: String { case terminal, changes }
    @Published var tab: Tab?
    @Published var width: CGFloat = 400
    /// One for each folder, so it is still there when you come back.
    private var terminals: [String: TerminalModel] = [:]
    func terminal(_ folder: String?) -> TerminalModel {
        let place = folder ?? NSHomeDirectory()
        if let t = terminals[place] { return t }
        let t = TerminalModel(folder: place)
        terminals[place] = t
        return t
    }
    func toggle(_ t: Tab) { tab = tab == t ? nil : t }
}

struct SideView: View {
    @ObservedObject var side: Side
    @ObservedObject var model: ChatModel
    @Namespace private var drop
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                tab("Terminal", .terminal)
                if model.folder != nil { tab("Changes", .changes) }
                Spacer()
                Button { side.tab = nil } label: { Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)) }
                    .buttonStyle(RoundButton(solid: false, bare: true)).help("Close").accessibilityLabel("Close side panel")
            }.padding(.horizontal, 10).frame(height: 48)
            if side.tab == .changes, let f = model.folder { Changes(model: model, folder: f).id(f) } else {
                let t = side.terminal(model.folder)
                TerminalPane(terminal: t) { words in
                    model.draft += (model.draft.isEmpty ? "" : "\n") + "From my terminal:\n```\n\(words)\n```\n"
                }.id(ObjectIdentifier(t))
            }
        }
        .background(Look.side)
    }

    private func tab(_ name: String, _ t: Side.Tab) -> some View {
        let on = side.tab == t || (t == .terminal && model.folder == nil)
        return Button { withAnimation(still ? nil : .spring(duration: 0.38, bounce: 0.25)) { side.tab = t } } label: {
            Text(name).font(.system(size: 13, weight: on ? .medium : .regular)).foregroundStyle(on ? Look.text : Look.quiet)
                .padding(.horizontal, 12).frame(height: 28).background { if on { Capsule().fill(Look.said).matchedGeometryEffect(id: "tab", in: drop) } }.contentShape(Capsule())
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct Changes: View {
    @ObservedObject var model: ChatModel
    let folder: String
    @State private var all: [Workspace.Changed]?
    @State private var looked = false
    @State private var closed: Set<String> = []

    var body: some View {
        Group {
            if let all, !all.isEmpty {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        HStack(spacing: 8) {
                            Text(all.count == 1 ? "1 file" : "\(all.count) files").foregroundStyle(Look.quiet)
                            Text("+\(all.reduce(0) { $0 + $1.added })").foregroundStyle(Look.added)
                            Text("−\(all.reduce(0) { $0 + $1.removed })").foregroundStyle(Look.removed)
                            Spacer()
                            Button("Ask to commit") { model.draft = "Commit these changes with a short, clear message." }.buttonStyle(QuietButton())
                        }.font(.system(size: 12))
                        ForEach(all) { c in
                            VStack(alignment: .leading, spacing: 6) {
                                Button { if closed.remove(c.path) == nil { closed.insert(c.path) } } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Look.quiet).rotationEffect(.degrees(closed.contains(c.path) ? 0 : 90))
                                        Text(c.path).foregroundStyle(Look.text).lineLimit(1).truncationMode(.head)
                                        if c.isNew { Text("new").foregroundStyle(Look.quiet) }
                                        Spacer(minLength: 4)
                                        if c.added > 0 { Text("+\(c.added)").foregroundStyle(Look.added) }
                                        if c.removed > 0 { Text("−\(c.removed)").foregroundStyle(Look.removed) }
                                    }.font(.system(size: 12, design: .monospaced)).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                if !closed.contains(c.path), c.lines != ["@"], !c.lines.isEmpty { DiffBox(lines: c.lines, language: Syntax.language(of: c.path)) }
                            }
                        }
                    }.padding(.horizontal, 14).padding(.bottom, 14)
                }
            } else {
                Text(!looked ? "" : all == nil ? "This folder isn’t in git, so there’s nothing to compare with." : "No changes since the last commit.")
                    .font(Look.words(15)).foregroundStyle(Look.quiet).multilineTextAlignment(.center).padding(30).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: model.touched) { await look() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in Task { await look() } }
    }

    private func look() async {
        let f = folder
        all = await Task.detached { (try? Workspace(f))?.changes() }.value
        looked = true
    }
}
