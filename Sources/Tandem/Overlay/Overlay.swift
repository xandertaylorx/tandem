import AppKit
import SwiftUI
import TandemCore

struct Mark: Identifiable, Equatable {
    let id = UUID()
    var kind: MarkKind?
    var rect: CGRect
    var points: [CGPoint] = []
    var text = ""
    var color: RGB
    var background: RGB?
    /// Where the words go, measured from the corner of `rect` so they move with it.
    var label: CGRect?
    var filled = false
    /// Its place among steps laid out by the app: boxes count up from 0, and the arrow after box n is 100 + n.
    var step: Int?
    /// How large words are set, so they suit the display.
    var scale: CGFloat = 1
    /// Ends in an arrowhead.
    var pointed = false
    /// The control this drawing belongs to. It follows the control as the page scrolls.
    var anchor: Int?
    var hidden = false
    var width = 4.0
    /// The sketch it is part of.
    var sketch: UUID?
}

/// A card that stays put until it is changed, such as a scoreboard.
struct Pin: Equatable { var place: PinPlace; var text: String; var points: [String] = []; var color: RGB; var area: CGRect; var until: Date?; var background: RGB? }
struct Big: Equatable { let id = UUID(); var text: String; var area: CGRect; var color: RGB; var background: RGB? }

struct Board: Equatable {
    var title: String
    var area: CGRect
    /// Below the title and inside the edges.
    var inside: CGRect { let k = Words.scale(area.width * 1.1); return CGRect(x: area.minX + 34 * k, y: area.minY + 76 * k, width: area.width - 68 * k, height: area.height - 106 * k) }
}

/// A picture made of many drawings that belong together. `paper` puts a sheet behind it.
struct Sketch: Identifiable, Equatable { let id = UUID(); var name: String; var rect: CGRect; var paper: Bool }

struct NumberTag: Identifiable { let id: Int; let point: CGPoint }

/// Everything Tandem draws on top of the screen. Positions are in global top-left coordinates.
@MainActor
final class OverlayModel: ObservableObject {
    @Published var marks: [Mark] = []
    @Published var numbers: [NumberTag] = []
    @Published var grid: CGRect?
    @Published var pins: [String: Pin] = [:]
    @Published var big: Big?
    @Published var board: Board?
    @Published var sketches: [Sketch] = []
    @Published var pointer: CGPoint?
    @Published var travel = 0.0
    @Published var hovered: UUID?
    @Published var bubble: Bubble?
    /// The display being controlled, outlined while Tandem is acting.
    @Published var working: CGRect?
}

@MainActor
final class Overlay {
    let model = OverlayModel()
    private var windows: [NSWindow] = []
    private let ax: AXReader
    private var follow: Timer?
    private var hidePointer: Task<Void, Never>?
    private var pen = RGB(name: "red")!
    private var paper: RGB?
    private var hideBig: Task<Void, Never>?
    private let stream: ScreenStream
    /// What each drawing that is not on a known control is holding on to.
    private var trackers: [UUID: Tracker] = [:]
    private var seenChanges = -1
    /// What Tandem last pointed at, drew or clicked. Replies appear beside it.
    private var subject: CGRect?
    /// Controls on the screen right now, so a reply does not sit on one.
    var controls: [CGRect] = []
    /// Tandem's own panel, if it is open.
    var panelFrame: () -> CGRect? = { nil }
    private var waiting: [(text: String, stays: Bool)] = []
    private var talking: Task<Void, Never>?
    var width = 4.0

    /// `hidden` keeps everything in memory, for drawing to a file.
    init(ax: AXReader, stream: ScreenStream, hidden: Bool = false) {
        self.ax = ax
        self.stream = stream
        if hidden { return }
        build()
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.build() }
        }
    }

    private func build() {
        windows.forEach { $0.close() }
        windows = NSScreen.screens.map { screen in
            let w = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.backgroundColor = .clear
            w.isOpaque = false
            w.hasShadow = false
            w.ignoresMouseEvents = true
            w.level = .screenSaver
            w.hidesOnDeactivate = false
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            w.contentView = NSHostingView(rootView: OverlayView(model: model, origin: Displays.flip(screen.frame).origin,
                                                                size: screen.frame.size, remove: { [weak self] in self?.remove($0) }))
            w.setFrame(screen.frame, display: true)
            w.orderFrontRegardless()
            return w
        }
    }

    // MARK: Replies

    /// Types a reply out near what it is about. One that arrives while another is being read waits for it.
    func say(_ text: String, stays: Bool = false) {
        waiting.append((text, stays))
        guard talking == nil else { return }
        talking = Task {
            while !waiting.isEmpty, !Task.isCancelled {
                let next = waiting.removeFirst()
                await show(next.text, stays: next.stays)
                guard !Task.isCancelled, let b = model.bubble else { continue }
                let typed = b.started.addingTimeInterval(b.typing), brief = min(2.5, 0.5 + Double(b.text.count) * 0.025)
                while !Task.isCancelled, model.bubble?.id == b.id {
                    let read = Date().timeIntervalSince(typed)
                    if !waiting.isEmpty ? read > brief : (!b.stays && model.hovered != b.id && read > b.reading) { break }
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) { model.bubble = nil }
            talking = nil
        }
    }

    /// Takes the reply away. The next one starts with nothing to point at.
    func hush() {
        talking?.cancel()
        talking = nil
        waiting = []
        subject = nil
        if model.bubble != nil { withAnimation(.easeOut(duration: 0.18)) { model.bubble = nil } }
    }

    private func show(_ text: String, stays: Bool) async {
        let (screen, bounds) = here()
        var b = Bubble(text, scale: Bubble.scale(bounds))
        b.stays = stays
        b.from = subject.map { CGPoint(x: $0.midX, y: $0.midY) }
        let clutter = await look(at: screen, bounds)
        guard !Task.isCancelled else { return }
        b.origin = spot(for: b.size, on: bounds, clutter, current: model.bubble?.rect)
        b.dark = suits(dark: b.rect, clutter)
        b.started = Date()
        model.bubble = b
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }

    /// The display the reply belongs on.
    private func here() -> (CGDirectDisplayID, CGRect) {
        let id = Displays.holding(subject ?? panelFrame())
        return (id, CGDisplayBounds(id))
    }

    private func look(at screen: CGDirectDisplayID, _ bounds: CGRect) async -> Clutter? {
        guard stream.running, stream.displayID == screen else { return nil }
        let source = stream, quiet = sheets
        return await Task.detached(priority: .userInitiated) { source.gray().map { Clutter($0, display: bounds, quiet: quiet) } }.value
    }

    /// Everything Tandem has put on the screen that a reply must not hide, and the mouse pointer.
    private func solid() -> [CGRect] {
        var out = model.marks.filter { !$0.hidden }.flatMap { m -> [CGRect] in
            (m.kind == nil && !m.filled ? Layout.trail(m.points, width: m.width) : [m.rect]) + (m.label.map { [$0.offsetBy(dx: m.rect.minX, dy: m.rect.minY)] } ?? [])
        }
        if let subject { out.append(subject) }
        if let panel = panelFrame() { out.append(panel) }
        for p in [model.pointer, CGEvent(source: nil)?.location].compactMap({ $0 }) { out.append(CGRect(x: p.x - 6, y: p.y - 6, width: 30, height: 32)) }
        if let b = model.board { out.append(CGRect(x: b.area.minX, y: b.area.minY, width: b.area.width * 0.5, height: b.inside.minY - b.area.minY)) }
        out += model.sketches.map(\.rect)
        return out + model.pins.values.map { PinView.room($0, onBoard: $0.area == model.board?.area) }
    }

    func spot(for size: CGSize, on bounds: CGRect, _ clutter: Clutter?, current: CGRect? = nil) -> CGPoint {
        // On a sheet, the reply is part of the drawing.
        let sheet = model.board.map(\.area).flatMap { $0.width > size.width * 1.5 && $0.height > size.height * 3 ? $0.insetBy(dx: 10, dy: 10) : nil }
        let area = sheet ?? NSScreen.screens.map { Displays.flip($0.visibleFrame) }.first { bounds.contains(CGPoint(x: $0.midX, y: $0.midY)) } ?? bounds
        // With nothing pointed at, the panel is where the person was just looking.
        let near = subject ?? panelFrame() ?? CGRect(x: area.midX, y: area.minY, width: 0, height: 0)
        return Layout.settle(size, near: near, in: area, solid: solid(), controls: model.board == nil ? controls : [], clutter: clutter, current: current).origin
    }

    /// Paper of Tandem's own, which hides whatever the picture shows there.
    var sheets: [CGRect] { (model.board.map { [$0.area] } ?? []) + model.sketches.filter(\.paper).map(\.rect) }

    /// A dark bubble unless what is behind it is dark too. Without a picture to judge by, most dark-mode screens are dark.
    func suits(dark r: CGRect, _ clutter: Clutter?) -> Bool {
        clutter.map { $0.light(r) > 0.45 } ?? (NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) != .darkAqua)
    }

    // MARK: Sketches

    /// The sketch being drawn. Its coordinates run from 0 to 400 both ways.
    private var canvas: Sketch?

    /// Starts a picture somewhere clear, close to what is being talked about.
    func sketch(_ name: String, in window: CGRect) async {
        endSketch()
        let screen = Displays.holding(window), bounds = CGDisplayBounds(screen)
        sketch(name, in: window, on: bounds, await look(at: screen, bounds))
    }

    func sketch(_ name: String, in window: CGRect, on bounds: CGRect, _ clutter: Clutter?) {
        endSketch()
        let sheet = model.board?.inside
        let area = sheet ?? NSScreen.screens.map { Displays.flip($0.visibleFrame) }.first { bounds.contains(CGPoint(x: $0.midX, y: $0.midY)) } ?? bounds
        let near = subject ?? model.sketches.last?.rect ?? CGRect(x: (sheet ?? window).midX, y: (sheet ?? window).midY, width: 0, height: 0)
        // The reply can move out of the way; the picture gets first choice.
        let found = Layout.canvas(near: near, in: area, solid: solid(), clutter: clutter)
        let s = Sketch(name: name, rect: found.rect, paper: found.paper && sheet == nil)
        canvas = s
        model.sketches.append(s)
        reseat(s.rect)
    }

    /// Where a point of the drawing goes: on the sketch if there is one, otherwise straight onto the screen.
    func place(_ p: CGPoint, _ map: ScreenMap) -> CGPoint {
        guard let c = canvas else { return map.toScreen(p) }
        let r = c.rect.insetBy(dx: c.rect.width * 0.07, dy: c.rect.height * 0.07)
        return CGPoint(x: r.minX + p.x * r.width / 400, y: r.minY + p.y * r.height / 400)
    }

    func place(_ r: CGRect, _ map: ScreenMap) -> CGRect {
        let a = place(r.origin, map), b = place(CGPoint(x: r.maxX, y: r.maxY), map)
        return CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)
    }

    var sketching: Bool { canvas != nil }

    /// Tidies up: a picture that ran over its edges, or huddles in a corner, is fitted to its canvas.
    /// Returns false if nothing was drawn on it.
    @discardableResult func endSketch() -> Bool {
        guard let c = canvas else { return true }
        canvas = nil
        let mine = model.marks.indices.filter { model.marks[$0].sketch == c.id }
        guard let first = mine.first else { model.sketches.removeAll { $0.id == c.id }; return false }
        let all = mine.dropFirst().reduce(model.marks[first].rect) { $0.union(model.marks[$1].rect) }
        let space = c.rect.insetBy(dx: c.rect.width * 0.07, dy: c.rect.height * 0.07)
        guard all.width > 1, all.height > 1 else { return true }
        let k = min(1.6, space.width / all.width, space.height / all.height)
        guard !c.rect.insetBy(dx: 4, dy: 4).contains(all) || k > 1.2 else { return true }
        func move(_ p: CGPoint) -> CGPoint { CGPoint(x: space.midX + (p.x - all.midX) * k, y: space.midY + (p.y - all.midY) * k) }
        for i in mine {
            let r = model.marks[i].rect, o = move(r.origin)
            model.marks[i].rect = CGRect(x: o.x, y: o.y, width: r.width * k, height: r.height * k)
            model.marks[i].points = model.marks[i].points.map(move)
            model.marks[i].width *= k
            if model.marks[i].label != nil { model.marks[i].label = room(for: model.marks[i]) }
        }
        return true
    }

    /// Something was drawn after the reply appeared. The reply glides over to it, or out of its way.
    private func reseat(_ rect: CGRect? = nil) {
        let first = subject == nil && rect != nil
        if let rect { subject = rect }
        guard let b = model.bubble, first || solid().contains(where: { $0.intersects(b.rect) }) else { return }
        Task {
            let (screen, bounds) = here(), clutter = await look(at: screen, bounds)
            guard model.bubble?.id == b.id else { return }
            let to = spot(for: b.size, on: bounds, clutter), dark = suits(dark: CGRect(origin: to, size: b.size), clutter)
            withAnimation(.spring(duration: 0.45, bounce: 0.12)) { model.bubble?.origin = to; model.bubble?.dark = dark }
        }
    }

    // MARK: Drawing

    func add(_ kind: MarkKind, at rect: CGRect, anchor: Int?, text: String, seen: CFAbsoluteTime? = nil) {
        // A note on something already circled becomes that drawing's label.
        if kind == .note, let anchor, let i = model.marks.lastIndex(where: { $0.anchor == anchor && $0.text.isEmpty }) {
            model.marks[i].text = text
            model.marks[i].label = room(for: model.marks[i])
            return
        }
        // Each person or control wears one badge at a time.
        if kind == .tag, let anchor { model.marks.removeAll { $0.kind == .tag && $0.anchor == anchor } }
        var mark = Mark(kind: kind, rect: rect, text: text, color: pen, background: paper, anchor: anchor, width: width)
        mark.scale = Words.scale(bounds(rect).width)
        mark.sketch = canvas?.id
        if let canvas { mark.width *= canvas.rect.width / 400 }
        if !text.isEmpty, ![.tag, .oval, .rect].contains(kind) { mark.label = room(for: mark) }
        model.marks.append(mark)
        if canvas != nil { return }
        reseat(rect)
        startFollowing()
        guard let i = model.marks.indices.last, isFree(model.marks[i]), stream.running else { return }
        // Found first, then drawn, so it never appears in the wrong place.
        let id = model.marks[i].id
        model.marks[i].hidden = true
        Task {
            let found = await stream.follow(rect, since: seen ?? CFAbsoluteTimeGetCurrent())
            guard let i = model.marks.firstIndex(where: { $0.id == id }) else { return }
            if let found { trackers[id] = found.tracker; model.marks[i].rect = found.rect }
            model.marks[i].hidden = false
        }
    }

    // MARK: Finding room for words

    private func bounds(_ r: CGRect) -> CGRect {
        CGDisplayBounds(Displays.holding(r.width > 0 ? r : r.insetBy(dx: -1, dy: -1)))
    }

    /// Every piece of text already on show, plus the lines and outlines words should not cross.
    private func taken(except id: UUID) -> [CGRect] {
        model.marks.filter { $0.id != id && !$0.hidden }.flatMap { m -> [CGRect] in
            var out: [CGRect] = []
            if let l = m.label { out.append(l.offsetBy(dx: m.rect.minX, dy: m.rect.minY)) }
            if m.kind == nil, !m.filled { out += Layout.trail(m.points, width: m.width) }
            if let k = m.kind, k.points, k != .highlight { out.append(m.rect) }
            if m.kind == .rect || m.kind == .oval, !m.text.isEmpty { out.append(m.rect) }
            return out
        }
    }

    private func room(for m: Mark) -> CGRect {
        let size = Words.size(m.text, m.kind == .write ? .write : .note, m.scale), r = m.rect, screen = bounds(r)
        let area = m.kind == .write || m.kind == .note ? model.board.map { b in b.area.contains(r.origin) ? b.inside.insetBy(dx: -14, dy: -14) : screen } ?? screen : screen
        let wanted: CGPoint
        switch m.kind {
        case .write, .note: wanted = m.anchor == nil ? r.origin : CGPoint(x: r.minX, y: r.maxY + 8)
        case .arrow:
            let tail = Arrow.ends(r, in: screen).tail
            wanted = CGPoint(x: tail.x - size.width / 2, y: tail.y < r.midY ? tail.y - size.height - 6 : tail.y + 6)
        default: wanted = CGPoint(x: r.midX - size.width / 2, y: r.minY - 20 - size.height > screen.minY + 30 ? r.minY - 20 - size.height : r.maxY + 20)
        }
        let own = m.kind?.points == true ? [r.insetBy(dx: -10, dy: -10)] : []
        return Layout.place(size, at: wanted, in: area, avoiding: taken(except: m.id) + own).offsetBy(dx: -r.minX, dy: -r.minY)
    }

    /// A sheet to draw on. A new one starts clean.
    func board(_ title: String, in area: CGRect) {
        clear()
        model.board = Board(title: title, area: area)
        pen = RGB(hex: 0x2563EB)
        paper = nil
    }

    private var steps: (names: [String], cycle: Bool)?

    /// Steps with arrows between them. The app decides where everything goes.
    func flow(_ names: [String], cycle: Bool, in area: CGRect) {
        if model.board == nil { board("", in: area) }
        model.marks.removeAll { $0.step != nil }
        steps = (names, cycle)
        defer { reseat() }
        let k = Words.scale(bounds(area).width)
        for (i, name) in names.enumerated() {
            var m = Mark(kind: .rect, rect: .zero, text: name, color: pen)
            m.step = i
            m.scale = k
            model.marks.append(m)
        }
        for i in 0..<(cycle ? names.count : names.count - 1) {
            var m = Mark(kind: nil, rect: .zero, color: RGB(hex: 0x6E6963), width: 4)
            m.step = 100 + i
            m.pointed = true
            model.marks.append(m)
        }
        fitSteps()
    }

    /// A card should not cover the drawing it explains, so on a board it goes to whichever side is free.
    private func clearest(_ asked: PinPlace, _ lines: Int) -> PinPlace {
        guard let b = model.board?.area, steps == nil, !model.marks.isEmpty else { return asked }
        let k = Words.scale(b.width * 1.1), h = (70 + CGFloat(lines) * 32) * k
        func spot(_ p: PinPlace) -> CGRect {
            let n = p.rawValue, w = (p == .top || p == .bottom ? 560 : PinView.wide) * k
            let x = n.hasSuffix("left") ? b.minX + 24 : n.hasSuffix("right") ? b.maxX - 24 - w : b.midX - w / 2
            let y = n.hasPrefix("top") ? b.minY + 48 : n.hasPrefix("bottom") ? b.maxY - 24 - h : b.midY - h / 2
            return CGRect(x: x, y: y, width: w, height: h)
        }
        func covered(_ p: PinPlace) -> CGFloat {
            model.marks.reduce(0) { let i = $1.rect.intersection(spot(p)); return $0 + (i.isNull ? 0 : i.width * i.height) }
        }
        return ([asked] + [.right, .left, .bottomright, .bottomleft, .bottom]).min { covered($0) < covered($1) } ?? asked
    }

    /// Shares the board between the steps and any card beside them.
    private func fitSteps() {
        guard let steps, var area = model.board?.inside else { return }
        let k = Words.scale(area.width * 1.1), n = steps.names.count
        for pin in model.pins.values where !pin.points.isEmpty {
            let name = pin.place.rawValue
            if name.hasSuffix("right") { area.size.width = min(area.width, model.board!.area.maxX - PinView.wide * k - 60 - area.minX) }
            else if name.hasSuffix("left") { let x = model.board!.area.minX + PinView.wide * k + 60; area = CGRect(x: x, y: area.minY, width: area.maxX - x, height: area.height) }
            else if name == "bottom" { area.size.height -= 60 + CGFloat(pin.points.count) * 34 * k }
            else if name == "top" { let d = 60 + CGFloat(pin.points.count) * 34 * k; area = CGRect(x: area.minX, y: area.minY + d, width: area.width, height: area.height - d) }
        }
        let boxes = steps.cycle ? Layout.cycle(n, in: area, scale: k) : Layout.flow(n, in: area, scale: k)
        for i in model.marks.indices {
            guard let s = model.marks[i].step else { continue }
            if s < 100 { model.marks[i].rect = boxes[s]; continue }
            let a = boxes[s - 100], b = boxes[(s - 99) % n]
            let from = Layout.edge(of: a, towards: CGPoint(x: b.midX, y: b.midY)), to = Layout.edge(of: b, towards: CGPoint(x: a.midX, y: a.midY))
            model.marks[i].points = [from, to]
            model.marks[i].rect = CGRect(x: min(from.x, to.x), y: min(from.y, to.y), width: abs(from.x - to.x), height: abs(from.y - to.y))
        }
    }

    /// Finds both shapes by what they say.
    func link(_ a: String, _ b: String, _ text: String) {
        func find(_ s: String) -> CGRect? {
            let want = s.lowercased(), shapes = model.marks.filter { $0.kind == .rect || $0.kind == .oval }
            return (shapes.last { $0.text.lowercased() == want } ?? shapes.last { $0.text.lowercased().contains(want) || (!$0.text.isEmpty && want.contains($0.text.lowercased())) })?.rect
        }
        if let from = find(a), let to = find(b), from != to { connect(from, to, text) }
    }

    /// Coordinates given for an arrow are often a little off. If there is a shape there, that is what was meant.
    private func snap(_ r: CGRect) -> CGRect {
        let c = CGPoint(x: r.midX, y: r.midY)
        return model.marks.filter { $0.kind == .rect || $0.kind == .oval }.map(\.rect).filter { $0.insetBy(dx: -30, dy: -30).contains(c) }
            .min { hypot($0.midX - c.x, $0.midY - c.y) < hypot($1.midX - c.x, $1.midY - c.y) } ?? r
    }

    func card(_ place: PinPlace, _ lines: [String], in area: CGRect) {
        let place = clearest(place, lines.count)
        model.pins["card \(place.rawValue)"] = Pin(place: place, text: lines[0], points: Array(lines.dropFirst()), color: pen, area: model.board?.area ?? area, background: paper)
        fitSteps()
        reseat()
    }

    /// An arrow between two shapes, touching the outline of each.
    func connect(_ a: CGRect, _ b: CGRect, _ text: String) {
        let a = snap(a), b = snap(b)
        let from = Layout.edge(of: a, towards: CGPoint(x: b.midX, y: b.midY)), to = Layout.edge(of: b, towards: CGPoint(x: a.midX, y: a.midY))
        let box = CGRect(x: min(from.x, to.x), y: min(from.y, to.y), width: abs(from.x - to.x), height: abs(from.y - to.y))
        var m = Mark(kind: nil, rect: box, points: [from, to], text: text, color: pen, background: paper, width: max(3, width))
        m.pointed = true
        m.scale = Words.scale(bounds(box).width)
        if !text.isEmpty {
            let size = Words.size(text, .note, m.scale), screen = bounds(box)
            // Beside the line, clear of both shapes.
            let level = abs(from.x - to.x) > abs(from.y - to.y)
            let wanted = level ? CGPoint(x: box.midX - size.width / 2, y: box.midY - size.height - 10) : CGPoint(x: box.midX + 12, y: box.midY - size.height / 2)
            m.label = Layout.place(size, at: wanted, in: screen, avoiding: taken(except: m.id) + Layout.trail(m.points, width: 6) + [a, b], gap: 4)
                .offsetBy(dx: -box.minX, dy: -box.minY)
        }
        model.marks.append(m)
    }

    func pin(_ name: String, _ place: PinPlace, _ text: String, in area: CGRect) {
        model.pins[name] = text.isEmpty ? nil : Pin(place: place, text: text, color: pen, area: area, background: paper)
        reseat()
    }

    func big(_ text: String, in area: CGRect, hold: Double = 2) {
        hideBig?.cancel()
        model.big = text.isEmpty ? nil : Big(text: text, area: area, color: pen, background: paper)
        hideBig = Task { try? await Task.sleep(for: .seconds(hold)); if !Task.isCancelled { model.big = nil } }
    }

    /// A countdown everyone can see, with a sound at the end.
    func timer(_ seconds: Double, _ name: String, in area: CGRect) {
        let key = "timer \(name)", end = Date().addingTimeInterval(seconds)
        model.pins[key] = Pin(place: .topright, text: name, color: pen, area: area, until: end, background: paper)
        Task {
            try? await Task.sleep(for: .seconds(seconds))
            // It may have been cleared or replaced since.
            guard model.pins[key]?.until == end else { return }
            model.pins[key] = nil
            NSSound(named: "Glass")?.play()
            big(name.isEmpty ? "Time’s up" : "\(name): time’s up", in: area, hold: 5)
        }
    }

    func line(_ points: [CGPoint], filled: Bool = false) {
        let xs = points.map(\.x), ys = points.map(\.y)
        let box = CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
        var m = Mark(kind: nil, rect: box, points: points, color: pen, width: width)
        m.filled = filled
        m.sketch = canvas?.id
        if let canvas { m.width *= canvas.rect.width / 400 }
        model.marks.append(m)
        if canvas == nil { reseat() }
    }

    /// A colour nobody has heard of leaves the pen as it was. It is not worth another turn.
    func color(_ name: String, _ background: String?) {
        if let c = RGB(name: name) { pen = c }
        paper = background.flatMap(RGB.init(name:))
    }

    func numbers(_ map: ScreenMap) {
        showChoices(map.elements.filter { !["password", "text", "image"].contains($0.role) && !$0.state.contains("disabled") })
    }

    func showChoices(_ choices: [ScreenElement]) {
        model.grid = nil
        model.numbers = choices
            .map { NumberTag(id: $0.id, point: CGPoint(x: $0.frame.minX, y: $0.frame.minY)) }
    }

    func clear() {
        model.marks = []
        model.grid = nil
        model.numbers = []
        model.pins = [:]
        model.board = nil
        model.sketches = []
        canvas = nil
        steps = nil
        trackers = [:]
        width = 4
        model.big = nil
        model.pointer = nil
        model.hovered = nil
        setClickable(false)
        follow?.invalidate()
        follow = nil
    }

    func clearNumbers() { if !model.numbers.isEmpty { model.numbers = [] } }
    var isEmpty: Bool { model.marks.isEmpty && model.board == nil && model.pins.isEmpty }

    private func remove(_ id: UUID) {
        if model.bubble?.id == id { talking?.cancel(); talking = nil; waiting = []; withAnimation(.easeOut(duration: 0.15)) { model.bubble = nil } }
        model.marks.removeAll { $0.id == id || $0.sketch == id }
        model.sketches.removeAll { $0.id == id }
        model.hovered = nil
        setClickable(false)
    }

    /// Keeps drawings attached to the controls they point at.
    private func startFollowing() {
        guard follow == nil else { return }
        follow = Timer.scheduledTimer(withTimeInterval: 0.033, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.reposition(); self?.track() }
        }
    }

    /// Not on a known control, and pointing at something rather than free-standing.
    private func isFree(_ m: Mark) -> Bool { m.kind?.points == true && model.board == nil && m.sketch == nil && m.anchor.flatMap(ax.element) == nil }
    private var tracking = false
    /// Holds drawings to whatever they were drawn around, in apps that have no controls to follow.
    private func track() {
        guard !tracking, stream.running, stream.changeCount != seenChanges else { return }
        let bounds = CGDisplayBounds(stream.displayID)
        let free = model.marks.filter { isFree($0) && trackers[$0.id] != nil && bounds.intersects($0.rect) }
        trackers = trackers.filter { t in free.contains { $0.id == t.key } }
        guard !free.isEmpty else { return }
        seenChanges = stream.changeCount
        tracking = true
        let known = trackers, stream = stream
        Task {
            let (next, moved) = await Task.detached(priority: .userInitiated) { () -> ([UUID: Tracker], [UUID: CGPoint]) in
                var next = known, moved: [UUID: CGPoint] = [:]
                guard let f = stream.gray() else { return (next, moved) }
                let k = CGFloat(f.width) / bounds.width
                for m in free {
                    if var t = known[m.id] {
                        if t.update(f) { moved[m.id] = CGPoint(x: bounds.minX + t.center.x / k, y: bounds.minY + t.center.y / k) }
                        next[m.id] = t
                    }
                }
                return (next, moved)
            }.value
            for (id, t) in next where trackers[id] != nil { trackers[id] = t }
            for (id, p) in moved {
                guard let i = model.marks.firstIndex(where: { $0.id == id }) else { continue }
                let r = model.marks[i].rect, dx = p.x - r.midX, dy = p.y - r.midY
                // Ignore shimmer, and glide rather than jump.
                if hypot(dx, dy) > 1.2 { model.marks[i].rect = r.offsetBy(dx: dx * 0.75, dy: dy * 0.75) }
            }
            tracking = false
        }
    }

    private var repositioning = false
    private var lastReposition = Date.distantPast
    private func reposition() {
        let anchored = model.marks.compactMap { m in m.anchor.flatMap { a in ax.element(a).map { (m.id, $0) } } }
        guard !anchored.isEmpty, !repositioning, Date().timeIntervalSince(lastReposition) > 0.09 else { return }
        lastReposition = Date()
        repositioning = true
        Task {
            let frames = await ax.perform { anchored.map { ($0.0, $0.1.frame) } }
            for (id, frame) in frames {
                guard let i = model.marks.firstIndex(where: { $0.id == id }) else { continue }
                let gone = frame == nil || frame!.width < 1
                if model.marks[i].hidden != gone { model.marks[i].hidden = gone }
                if let frame, !gone, model.marks[i].rect != frame { model.marks[i].rect = frame }
            }
            repositioning = false
        }
    }

    /// Drawings let clicks through, except on the close button that appears on hover.
    func pointerMoved() {
        guard !model.marks.isEmpty || model.bubble != nil, let p = CGEvent(source: nil)?.location else { return }
        if let b = model.bubble, b.rect.insetBy(dx: -10, dy: -10).contains(p) {
            if model.hovered != b.id { model.hovered = b.id }
            setClickable(hypot(p.x - b.origin.x - 2, p.y - b.origin.y - 2) < 13)
            return
        }
        // A sketch is one thing. Its parts are not removed one by one.
        if let s = model.sketches.last(where: { $0.rect.insetBy(dx: -26, dy: -26).contains(p) }) {
            if model.hovered != s.id { model.hovered = s.id }
            setClickable(Self.closeButton(s.rect).insetBy(dx: -4, dy: -4).contains(p))
            return
        }
        let hit = model.marks.last { !$0.hidden && $0.sketch == nil && $0.rect.insetBy(dx: -26, dy: -26).contains(p) }
        if model.hovered != hit?.id { model.hovered = hit?.id }
        setClickable(hit.map { Self.closeButton($0.rect).insetBy(dx: -4, dy: -4).contains(p) } ?? false)
    }

    private func setClickable(_ on: Bool) {
        for w in windows where w.ignoresMouseEvents == on { w.ignoresMouseEvents = !on }
    }

    static func closeButton(_ r: CGRect) -> CGRect { CGRect(x: r.minX - 24, y: r.minY - 24, width: 20, height: 20) }

    // MARK: Pointer

    func movePointer(_ p: CGPoint, _ duration: Double) {
        model.travel = duration
        model.pointer = p
        subject = CGRect(x: p.x - 10, y: p.y - 10, width: 20, height: 20)
        hidePointer?.cancel()
        hidePointer = Task {
            try? await Task.sleep(for: .seconds(2.5))
            if !Task.isCancelled { model.pointer = nil }
        }
    }
}

struct OverlayView: View {
    @ObservedObject var model: OverlayModel
    let origin: CGPoint
    let size: CGSize
    let remove: (UUID) -> Void
    var still = false
    var moment: Double?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var animate: Bool { !reduceMotion && !still }

    private func here(_ r: CGRect) -> Bool { CGRect(origin: origin, size: size).contains(CGPoint(x: r.midX, y: r.midY)) }
    private func local(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x - origin.x, y: p.y - origin.y) }
    private func local(_ r: CGRect) -> CGRect { r.offsetBy(dx: -origin.x, dy: -origin.y) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            if let w = model.working, abs(w.minX - origin.x) < 1, abs(w.minY - origin.y) < 1 {
                Rectangle().strokeBorder(Palette.accent.opacity(0.7), lineWidth: 2).transition(.opacity)
            }
            if let board = model.board, here(board.area) { BoardView(board: board, area: local(board.area)).transition(.opacity) }
            ForEach(model.sketches) { s in
                if s.paper, here(s.rect) {
                    let r = local(s.rect)
                    RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color(RGB(hex: 0xFDFCFB))).shadow(color: .black.opacity(0.24), radius: 18, y: 7)
                        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.black.opacity(0.08)))
                        .frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY).transition(.opacity)
                }
            }
            ForEach(model.marks.filter { !$0.hidden }) { m in
                MarkView(mark: m, rect: local(m.rect), points: m.points.map(local), bounds: size,
                         onBoard: m.sketch != nil || model.board.map { $0.area.intersects(m.rect.insetBy(dx: -1, dy: -1)) } ?? false, animate: animate)
            }
            ForEach(model.marks.filter { !$0.hidden }.map { ($0.id, $0.rect) } + model.sketches.map { ($0.id, $0.rect) }, id: \.0) { id, rect in
                if model.hovered == id {
                    let b = local(Overlay.closeButton(rect))
                    Button { remove(id) } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 18))
                            .symbolRenderingMode(.palette).foregroundStyle(.white, .black.opacity(0.8))
                    }
                    .buttonStyle(.plain).accessibilityLabel("Remove drawing").position(x: b.midX, y: b.midY)
                }
            }
            ForEach(model.pins.sorted { $0.key < $1.key }, id: \.key) { _, pin in
                if here(pin.area) { PinView(pin: pin, area: local(pin.area), onBoard: pin.area == model.board?.area) }
            }
            if let big = model.big, here(big.area) {
                BigView(text: big.text, area: local(big.area), animate: animate,
                        color: big.color, background: big.background).id(big.id)
            }
            ForEach(model.numbers) { n in
                let p = local(n.point)
                Text("\(n.id)").font(.system(size: 11, weight: .bold, design: .rounded)).foregroundStyle(.black)
                    .padding(.horizontal, 4).padding(.vertical, 1).background(Palette.accent, in: RoundedRectangle(cornerRadius: 4))
                    .position(x: p.x + 6, y: p.y + 4)
            }
            if let grid = model.grid, here(grid) {
                ForEach(1...9, id: \.self) { n in
                    if let cell = Instant.cell(n, in: local(grid)) {
                        ZStack {
                            Rectangle().strokeBorder(.black.opacity(0.6), lineWidth: 2)
                            Rectangle().strokeBorder(Palette.accent, lineWidth: 1)
                            Circle().fill(Palette.accent).frame(width: 4, height: 4).shadow(radius: 1)
                            Text("\(n)").font(.system(size: 12, weight: .bold, design: .rounded))
                                .foregroundStyle(.black).frame(width: 18, height: 18).background(Palette.accent, in: Circle())
                                .offset(y: -min(18, cell.height / 4))
                        }
                        .frame(width: cell.width, height: cell.height)
                        .position(x: cell.midX, y: cell.midY)
                    }
                }
            }
            if let b = model.bubble, here(b.rect) {
                BubbleView(bubble: b, hovered: model.hovered == b.id, animate: animate, close: { remove(b.id) }, moment: moment)
                    .offset(x: b.origin.x - origin.x, y: b.origin.y - origin.y).id(b.id).transition(.opacity)
            }
            if let p = model.pointer {
                let q = local(p)
                PointerView().position(x: q.x + 9, y: q.y + 11)
                    .animation(model.travel > 0 && animate ? .easeInOut(duration: model.travel) : nil, value: model.pointer)
                    .transition(.opacity)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .animation(.easeOut(duration: 0.2), value: model.working)
        .animation(.easeOut(duration: 0.18), value: model.board)
        .animation(.easeOut(duration: 0.18), value: model.sketches)
    }
}

enum Palette { static let accent = Color(nsColor: Look.tone(0xD97757)) }

/// Cards drawn over live video need to read against anything.
struct PinView: View {
    let pin: Pin
    let area: CGRect
    var onBoard = false
    static let wide: CGFloat = 330

    /// About how much of the screen a card takes up.
    static func room(_ pin: Pin, onBoard: Bool) -> CGRect {
        let k = onBoard ? Words.scale(pin.area.width * 1.1) : 1, n = pin.place.rawValue, a = pin.area
        let w = (pin.points.isEmpty ? 60 + CGFloat(pin.text.count + (pin.until == nil ? 0 : 5)) * 15 : pin.place == .top || pin.place == .bottom ? 560 : wide) * k
        let h = pin.points.isEmpty ? 54 : (76 + CGFloat(pin.points.reduce(0) { $0 + 1 + $1.count / 34 }) * 32) * k
        return CGRect(x: n.hasSuffix("left") ? a.minX + 24 : n.hasSuffix("right") ? a.maxX - 24 - w : a.midX - w / 2,
                      y: n.hasPrefix("top") ? a.minY + 48 : n.hasPrefix("bottom") ? a.maxY - 24 - h : a.midY - h / 2, width: w, height: h)
    }
    private var alignment: Alignment {
        switch pin.place {
        case .top: return .top
        case .bottom: return .bottom
        case .left: return .leading
        case .right: return .trailing
        case .topleft: return .topLeading
        case .topright: return .topTrailing
        case .bottomleft: return .bottomLeading
        case .bottomright: return .bottomTrailing
        }
    }
    private var back: RGB { pin.background ?? (onBoard ? RGB(hex: 0xF1EEEA) : .plate) }
    var body: some View {
        if pin.points.isEmpty { chip } else { list }
    }

    private var list: some View {
        let k = onBoard ? Words.scale(area.width * 1.1) : 1, across = pin.place == .top || pin.place == .bottom
        let width = min((across ? 560 : Self.wide) * k, area.width - 48), accent = pin.color.contrast(back) >= 3 ? pin.color : back.contrast(.paper) > 4 ? .paper : .ink
        return VStack(alignment: .leading, spacing: 11) {
            Text(pin.text).font(.system(size: 20 * k, weight: .bold)).foregroundStyle(Color(RGB.paper.readable(on: back)))
            ForEach(Array(pin.points.enumerated()), id: \.offset) { _, line in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Circle().fill(Color(accent)).frame(width: 7, height: 7).offset(y: -2)
                    Text(line).font(.system(size: 16 * k)).lineSpacing(3).foregroundStyle(Color(RGB.paper.readable(on: back)))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, 22).padding(.vertical, 18).frame(width: width, alignment: .leading)
        .background(Color(back).opacity(0.95), in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.white.opacity(0.14)))
        .compositingGroup().shadow(color: .black.opacity(onBoard ? 0 : 0.32), radius: 14, y: 5)
        .padding(24).padding(.top, pin.place.rawValue.hasPrefix("top") ? 24 : 0)
        .frame(width: area.width, height: area.height, alignment: alignment)
        .offset(x: area.minX, y: area.minY)
    }

    private var chip: some View {
        Group {
            if let end = pin.until {
                HStack(spacing: 12) {
                    if !pin.text.isEmpty { Text(pin.text) }
                    Text(timerInterval: min(Date(), end)...end, countsDown: true)
                }
            } else { Text(pin.text) }
        }
            .font(.system(size: 26, weight: .semibold, design: .rounded)).monospacedDigit().multilineTextAlignment(.center)
            .foregroundStyle(Color(pin.background.map { pin.color.readable(on: $0) } ?? .paper)).contentTransition(.numericText())
            .padding(.horizontal, 20).padding(.vertical, 11)
            .background(Color(back).opacity(0.92), in: RoundedRectangle(cornerRadius: 18))
            .shadow(color: .black.opacity(0.3), radius: 10, y: 4)
            .frame(maxWidth: max(120, area.width - 48), alignment: .center)
            .fixedSize()
            .padding(24).padding(.top, pin.place.rawValue.hasPrefix("top") ? 24 : 0)
            .frame(width: area.width, height: area.height, alignment: alignment)
            .offset(x: area.minX, y: area.minY)
            .animation(.snappy, value: pin.text)
    }
}

struct BigView: View {
    let text: String
    let area: CGRect
    let animate: Bool
    let color: RGB
    let background: RGB?
    @State private var shown = false
    var body: some View {
        let size = min(150, max(44, area.width / CGFloat(max(4, text.count)) * 1.25))
        Text(text).font(.system(size: size, weight: .heavy, design: .rounded)).foregroundStyle(Color(background.map { color.readable(on: $0) } ?? .paper))
            .padding(background == nil ? 0 : 18)
            .background(background.map { Color($0) } ?? .clear, in: RoundedRectangle(cornerRadius: 18))
            .shadow(color: .black.opacity(0.55), radius: 3, y: 2).shadow(color: .black.opacity(0.4), radius: 18)
            .multilineTextAlignment(.center).minimumScaleFactor(0.4)
            .scaleEffect(shown || !animate ? 1 : 0.4).opacity(shown || !animate ? 1 : 0)
            .frame(width: area.width * 0.92, height: area.height)
            .offset(x: area.minX + area.width * 0.04, y: area.minY)
            .onAppear { withAnimation(.spring(duration: 0.32, bounce: 0.45)) { shown = true } }
    }
}

struct PointerView: View {
    var body: some View {
        Image(systemName: "cursorarrow").font(.system(size: 24, weight: .bold))
            .foregroundStyle(Palette.accent)
            .shadow(color: .black, radius: 0.5).shadow(color: .black.opacity(0.5), radius: 3, y: 1)
    }
}

extension Color { init(_ c: RGB) { self.init(.sRGB, red: c.r, green: c.g, blue: c.b) } }

/// How words are set in drawings, and how much room they take.
enum Words {
    enum Style { case write, note }
    static let pad = CGSize(width: 13, height: 8)
    /// Words grow a little on big displays, which are used from further away.
    static func scale(_ width: CGFloat) -> CGFloat { min(1.6, max(1, width / 1350)) }
    static func font(_ s: Style, _ k: CGFloat) -> NSFont { .systemFont(ofSize: (s == .write ? 22 : 16) * k, weight: .semibold) }
    static func size(_ text: String, _ s: Style, _ k: CGFloat) -> CGSize {
        // Short lines are quicker to read, so long text wraps into a block instead of a strip.
        let widest: CGFloat = (s == .write ? 440 : 300) * k
        let r = (text as NSString).boundingRect(with: CGSize(width: widest, height: 2000), options: [.usesLineFragmentOrigin, .usesFontLeading],
                                                attributes: [.font: font(s, k)])
        return CGSize(width: ceil(r.width) + pad.width * 2 + 2, height: ceil(r.height) + pad.height * 2)
    }
}

struct BoardView: View {
    let board: Board
    let area: CGRect
    var body: some View {
        let k = Words.scale(area.width * 1.1)
        return RoundedRectangle(cornerRadius: 22).fill(Color(RGB(hex: 0xFDFCFB))).shadow(color: .black.opacity(0.35), radius: 26, y: 10)
            .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(.black.opacity(0.1)))
            .overlay(alignment: .topLeading) {
                Text(board.title).font(.system(size: 30 * k, weight: .bold)).foregroundStyle(Color(RGB.ink)).lineLimit(1).minimumScaleFactor(0.5)
                    .padding(.horizontal, 34 * k).padding(.top, 24 * k)
            }
            .frame(width: area.width, height: area.height).offset(x: area.minX, y: area.minY)
    }
}

struct MarkView: View {
    let mark: Mark
    let rect: CGRect
    let points: [CGPoint]
    let bounds: CGSize
    let onBoard: Bool
    let animate: Bool
    @State private var progress: CGFloat

    init(mark: Mark, rect: CGRect, points: [CGPoint], bounds: CGSize, onBoard: Bool, animate: Bool) {
        self.mark = mark; self.rect = rect; self.points = points; self.bounds = bounds; self.onBoard = onBoard; self.animate = animate
        _progress = State(initialValue: animate ? 0 : 1)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            switch mark.kind {
            case .circle: ink(Ring(rect: rect.insetBy(dx: -11, dy: -9)))
            case .box: ink(Path(roundedRect: rect.insetBy(dx: -7, dy: -7), cornerRadius: 9))
            case .underline: ink(Path { p in
                p.move(to: CGPoint(x: rect.minX, y: rect.maxY + 5))
                p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY + 5))
            })
            case .highlight:
                RoundedRectangle(cornerRadius: 5).fill(Color(mark.color).opacity(0.32))
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color(mark.color).opacity(0.8), lineWidth: 1.5))
                    .frame(width: rect.width + 10, height: rect.height + 8).position(x: rect.midX, y: rect.midY).opacity(Double(progress))
            case .arrow:
                let e = Arrow.ends(rect, in: CGRect(origin: .zero, size: bounds))
                ink(Arrow(tip: e.tip, tail: e.tail, bent: true))
            case .oval: solid(Ellipse())
            case .rect: solid(RoundedRectangle(cornerRadius: min(16, rect.height / 4)))
            case .tag:
                Text(mark.text).font(.system(size: 18, weight: .semibold)).foregroundStyle(Color(RGB.paper.readable(on: mark.color))).lineLimit(1).fixedSize()
                    .padding(.horizontal, 14).padding(.vertical, 6).background(Color(mark.color), in: Capsule())
                    .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
                    .position(x: rect.midX, y: max(24, rect.minY - (mark.anchor == nil ? 0 : rect.height * 0.35) - 22))
            case .note, .write: EmptyView()
            case nil:
                if mark.filled { 
                    let shape = Smooth(points: points, closed: true)
                    // A hint of an edge, so white on white still shows.
                    shape.fill(Color(mark.color)).overlay(shape.stroke(.black.opacity(mark.sketch == nil ? 0 : 0.12), lineWidth: 1.5)).opacity(Double(progress))
                }
                else if mark.pointed, points.count > 1 { ink(Arrow(tip: points[points.count - 1], tail: points[0], bent: false)) }
                else { ink(Smooth(points: points)) }
            }
            words
        }
        .onAppear { if animate { withAnimation(.easeOut(duration: mark.kind == nil && !mark.filled ? min(0.6, 0.15 + Double(points.count) * 0.015) : 0.25)) { progress = 1 } } }
        .accessibilityElement(children: .combine)
    }

    /// A dark edge outside the colour keeps a line visible on any background.
    private func ink<S: Shape>(_ s: S) -> some View {
        let shape = s.trim(from: 0, to: progress)
        return ZStack {
            if !onBoard { shape.stroke(.black.opacity(0.45), style: StrokeStyle(lineWidth: mark.width + 3, lineCap: .round, lineJoin: .round)) }
            // White or pale yellow would vanish on a white sheet.
            shape.stroke(Color(onBoard && mark.color.contrast(.paper) < 1.3 ? RGB(hex: 0x6E6963) : mark.color), style: StrokeStyle(lineWidth: mark.width, lineCap: .round, lineJoin: .round))
        }
    }

    private func solid<S: InsettableShape>(_ s: S) -> some View {
        s.fill(Color(mark.color)).overlay(s.strokeBorder(.black.opacity(0.12), lineWidth: 1.5))
            .overlay {
                Text(mark.text).font(.system(size: 20 * mark.scale, weight: .semibold)).foregroundStyle(Color(RGB.paper.readable(on: mark.color)))
                    .multilineTextAlignment(.center).minimumScaleFactor(0.55).padding(.horizontal, mark.kind == .oval ? rect.width * 0.12 : 10).padding(.vertical, 6)
            }
            .frame(width: rect.width, height: rect.height).position(x: rect.midX, y: rect.midY).opacity(Double(progress))
    }

    /// Always on something plain, in a colour that can be read against it.
    @ViewBuilder private var words: some View {
        if let l = mark.label, !mark.text.isEmpty {
            let bare = onBoard && mark.background == nil, back = mark.background ?? (onBoard ? RGB.paper : .plate)
            let color = mark.background == nil ? (onBoard ? RGB.ink : .paper) : mark.color.readable(on: back)
            Text(mark.text).font(Font(Words.font(mark.kind == .write ? .write : .note, mark.scale))).foregroundStyle(Color(color))
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, Words.pad.width).padding(.vertical, Words.pad.height)
                .frame(width: l.width, height: l.height, alignment: .leading)
                .background(Color(back).opacity(bare ? 0 : 0.95), in: RoundedRectangle(cornerRadius: 11))
                .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Color(mark.color), lineWidth: bare ? 0 : 2))
                .shadow(color: .black.opacity(bare ? 0 : 0.3), radius: 7, y: 2)
                .offset(x: rect.minX + l.minX, y: rect.minY + l.minY).opacity(Double(progress))
        }
    }
}

/// A curve through the points. Two points, or a sharp zigzag of a few, stay straight.
struct Smooth: Shape {
    let points: [CGPoint]
    var closed = false
    func path(in _: CGRect) -> Path {
        Path { p in
            guard let first = points.first else { return }
            p.move(to: first)
            guard points.count > 4 else { p.addLines(points); if closed { p.closeSubpath() }; return }
            let n = points.count
            for i in 0..<(closed ? n : n - 1) {
                let a = closed ? points[(i + n - 1) % n] : points[max(i - 1, 0)], b = points[i]
                let c = points[(i + 1) % n], d = closed ? points[(i + 2) % n] : points[min(i + 2, n - 1)]
                p.addCurve(to: c, control1: CGPoint(x: b.x + (c.x - a.x) / 6, y: b.y + (c.y - a.y) / 6),
                           control2: CGPoint(x: c.x - (d.x - b.x) / 6, y: c.y - (d.y - b.y) / 6))
            }
        }
    }
}

/// Goes round once. Long, thin things get rounded ends, so the ring hugs a row or a sentence.
struct Ring: Shape {
    let rect: CGRect
    func path(in _: CGRect) -> Path {
        if rect.width > rect.height * 2.4 { return Path(roundedRect: rect, cornerRadius: rect.height / 2) }
        return Path(ellipseIn: rect.insetBy(dx: -rect.width * 0.09, dy: -rect.height * 0.11))
    }
}

struct Arrow: Shape {
    let tip: CGPoint, tail: CGPoint, bent: Bool

    /// Comes in from the side with more room.
    static func ends(_ r: CGRect, in area: CGRect) -> (tip: CGPoint, tail: CGPoint) {
        let left = r.midX > area.midX, up = r.minY > area.minY + 130
        let tip = CGPoint(x: left ? r.minX - 8 : r.maxX + 8, y: r.midY)
        return (tip, CGPoint(x: tip.x + (left ? -96 : 96), y: tip.y + (up ? -58 : 58)))
    }

    func path(in _: CGRect) -> Path {
        Path { p in
            let bend = bent ? CGPoint(x: (tip.x + tail.x) / 2, y: tip.y) : CGPoint(x: (tip.x + tail.x) / 2, y: (tip.y + tail.y) / 2)
            p.move(to: tail)
            p.addQuadCurve(to: tip, control: bend)
            let a = atan2(tip.y - bend.y, tip.x - bend.x)
            p.move(to: CGPoint(x: tip.x + cos(a + 2.55) * 18, y: tip.y + sin(a + 2.55) * 18))
            p.addLine(to: tip)
            p.addLine(to: CGPoint(x: tip.x + cos(a - 2.55) * 18, y: tip.y + sin(a - 2.55) * 18))
        }
    }
}
