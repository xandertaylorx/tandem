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
    var width = 3.0
    /// The sketch or diagram it is part of.
    var sketch: UUID?
    var tone = Tone()
    /// Figures are joined by straight lines. A curve would invent values in between.
    var straight = false
    /// The bars of a chart, rising out of the base they share. The points are their tops, then one on the zero line.
    var pool = false
    /// For a value, how tall its bar is. It is carried up on top of it.
    var carried: CGFloat?
    /// A point on a line chart.
    var dot = false
    /// When it was first shown. It is drawn once, however often it moves or is covered and uncovered.
    var born = Date()
    /// How long after the rest of its diagram it appears.
    var delay = 0.0
    /// For a circle, the room between it and its neighbours.
    var gap: CGFloat?

    /// Everything it covers, which for a circle is more than what it goes round.
    var reach: CGRect { kind == .circle && sketch == nil ? Ring.bounds(rect, gap: gap) : rect }
}

struct Big: Equatable { let id = UUID(); var text: String; var area: CGRect; var color: RGB; var background: RGB? }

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
    @Published var splashes: [Splash] = []
    @Published var spoken: Spoken?
    @Published var steps: [StepDrop] = []
    /// How loud the voice is right now.
    var level: () -> Float = { 0 }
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
    private var pen = Palette.clay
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
    var width = 3.0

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
            (m.kind == nil && !m.filled ? Layout.trail(m.points, width: m.width) : [m.reach]) + (m.label.map { [$0.offsetBy(dx: m.rect.minX, dy: m.rect.minY)] } ?? [])
        }
        if let subject { out.append(subject) }
        if let panel = panelFrame() { out.append(panel) }
        for p in [model.pointer, CGEvent(source: nil)?.location].compactMap({ $0 }) { out.append(CGRect(x: p.x - 6, y: p.y - 6, width: 30, height: 32)) }
        if let b = model.board { out.append(b.area) }
        return out + model.sketches.map(\.rect) + model.pins.values.map(\.rect) + model.steps.map(\.rect)
    }

    func spot(for size: CGSize, on bounds: CGRect, _ clutter: Clutter?, current: CGRect? = nil) -> CGPoint {
        let area = visible(bounds)
        // With nothing pointed at, the panel is where the person was just looking.
        let near = subject ?? panelFrame() ?? CGRect(x: area.midX, y: area.minY, width: 0, height: 0)
        return Layout.settle(size, near: near, in: area, solid: solid(), controls: controls, clutter: clutter, current: current).origin
    }

    private func visible(_ bounds: CGRect) -> CGRect {
        NSScreen.screens.map { Displays.flip($0.visibleFrame) }.first { bounds.contains(CGPoint(x: $0.midX, y: $0.midY)) } ?? bounds
    }

    /// Paper of Tandem's own, which hides whatever the picture shows there.
    var sheets: [CGRect] { (model.board.map { [$0.area] } ?? []) + model.sketches.filter(\.paper).map(\.rect) }

    /// A dark bubble unless what is behind it is dark too. Without a picture to judge by, most dark-mode screens are dark.
    func suits(dark r: CGRect, _ clutter: Clutter?) -> Bool {
        clutter.map { $0.light(r) > 0.45 } ?? (NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) != .darkAqua)
    }

    // MARK: Drops

    /// Plays something once. Nothing waits for it.
    @discardableResult func play(_ kind: Splash.Kind) -> UUID? {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return nil }
        let s = Splash(kind: kind)
        model.splashes.append(s)
        Task { try? await Task.sleep(for: .seconds(s.life + 0.1)); model.splashes.removeAll { $0.id == s.id } }
        return s.id
    }

    /// The end of a circle that has just been wiped away. The next drawing may be reached from there.
    private var left: (end: CGPoint, color: RGB, width: Double, at: Date)?

    /// Carries the pen on to the next drawing. Returns how long that drawing waits for it.
    private func travel(to p: CGPoint) -> Double {
        defer { left = nil }
        guard let l = left, Date().timeIntervalSince(l.at) < 1.2, hypot(p.x - l.end.x, p.y - l.end.y) > 40,
              Displays.holding(CGRect(origin: l.end, size: CGSize(width: 1, height: 1))) == Displays.holding(CGRect(origin: p, size: CGSize(width: 1, height: 1))),
              play(.journey(l.end, p, l.color, l.width)) != nil else { return 0 }
        return 0.3
    }

    // MARK: Teaching

    /// Each circle is the next step of something being shown.
    var teaching = false

    /// Puts the next number beside a control. Pointing at the same one again does not count as another step.
    private func step(_ m: Mark) {
        let ring = m.reach, all = bounds(m.rect), r = StepDrop.radius
        func fits(_ p: CGPoint) -> Bool { all.insetBy(dx: r + 4, dy: r + 4).contains(p) }
        let corners = [CGPoint(x: ring.minX - 6, y: ring.minY - 6), CGPoint(x: ring.maxX + 6, y: ring.minY - 6),
                       CGPoint(x: ring.minX - 6, y: ring.maxY + 6), CGPoint(x: ring.maxX + 6, y: ring.maxY + 6)]
        let p = corners.first(where: fits) ?? CGPoint(x: min(all.maxX - r - 4, max(all.minX + r + 4, ring.midX)), y: min(all.maxY - r - 4, max(all.minY + r + 4, ring.maxY + r)))
        var next = StepDrop(number: 1, mark: m.id, target: m.rect, point: p, born: Date())
        if let i = model.steps.indices.last {
            let last = model.steps[i], shared = last.target.intersection(m.rect), same = !shared.isNull && shared.width * shared.height > last.target.width * last.target.height * 0.5
            // Kept as it is, but tied to the new circle.
            next = StepDrop(number: same ? last.number : last.number + 1, mark: m.id, target: m.rect, point: p, born: same ? last.born : Date())
            if same { next.from = last.from; model.steps.removeLast() } else {
                if Displays.holding(last.rect) == Displays.holding(next.rect) { next.from = place(of: last) }
                model.steps[i].point = place(of: last)
                model.steps[i].passed = Date()
            }
        }
        model.steps.append(next)
        Task {
            try? await Task.sleep(for: .seconds(StepDrop.linger + StepDrop.leave + 0.1))
            model.steps.removeAll { $0.passed.map { Date().timeIntervalSince($0) > StepDrop.linger + StepDrop.leave } ?? false }
        }
    }

    /// Where a drop is now, which moves as its circle follows the page.
    private func place(of s: StepDrop) -> CGPoint {
        guard let m = model.marks.first(where: { $0.id == s.mark }) else { return s.point }
        return CGPoint(x: s.point.x + m.rect.minX - s.target.minX, y: s.point.y + m.rect.minY - s.target.minY)
    }

    /// Everything has been shown.
    func endSteps() {
        guard !model.steps.isEmpty else { return }
        for i in model.steps.indices where model.steps[i].passed == nil {
            model.steps[i].point = place(of: model.steps[i])
            model.steps[i].passed = Date().addingTimeInterval(-StepDrop.linger)
        }
        Task { try? await Task.sleep(for: .seconds(StepDrop.leave + 0.1)); model.steps.removeAll { $0.passed != nil } }
    }

    // MARK: What is being said

    /// Shows what has been heard beside the drop that is listening.
    func hear(_ words: String, beside drop: CGRect, leftwards: Bool) {
        guard !words.isEmpty else { return lift() }
        var s = model.spoken?.gone == nil ? model.spoken ?? Spoken() : Spoken()
        let new = s.letters.isEmpty, before = s.shown
        s.beside = drop
        s.leftwards = leftwards
        s.scale = Words.scale(bounds(drop).width)
        s.hear(words)
        model.spoken = s
        guard new || s.shown != before else { return }
        Task {
            // Judged over all the room a line may take, so it does not change its mind halfway.
            let screen = Displays.holding(drop), all = CGDisplayBounds(screen)
            guard let clutter = await look(at: screen, all), let now = model.spoken else { return }
            var r = now.rect
            if leftwards { r.origin.x = r.maxX - Spoken.widest * now.scale }
            r.size.width = Spoken.widest * now.scale
            model.spoken?.tone = tone(r, clutter)
        }
    }

    /// The words rise away once they have been taken.
    func lift() {
        guard let s = model.spoken, s.gone == nil else { return }
        let now = Date()
        model.spoken?.gone = now
        Task { try? await Task.sleep(for: .seconds(SpokenView.lift + 0.05)); if model.spoken?.gone == now { model.spoken = nil } }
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
        // The same picture drawn again takes the place of the old one.
        if let old = model.sketches.last(where: { $0.settled && !name.isEmpty && $0.name.lowercased() == name.lowercased() }) {
            model.marks.removeAll { $0.sketch == old.id }
            model.sketches.removeAll { $0.id == old.id }
            open(Sketch(name: name, rect: old.canvas, paper: old.paper))
            return
        }
        let area = visible(bounds)
        let near = subject ?? model.sketches.last?.rect ?? CGRect(x: window.midX, y: window.midY, width: 0, height: 0)
        // The reply can move out of the way; the picture gets first choice.
        let found = Layout.canvas(near: near, in: area, solid: solid(), clutter: clutter)
        open(Sketch(name: name, rect: found.rect, paper: found.paper))
    }

    private func open(_ s: Sketch) {
        canvas = s
        model.sketches.append(s)
        reseat(s.rect)
    }

    /// Where a point of the drawing goes: on the sketch if there is one, otherwise straight onto the screen.
    func place(_ p: CGPoint, _ map: ScreenMap) -> CGPoint {
        if canvas == nil, let b = openBoard { return CGPoint(x: b.zero.x + p.x * b.unit, y: b.zero.y + p.y * b.unit) }
        guard let c = canvas else { return map.toScreen(p) }
        return CGPoint(x: c.zero.x + p.x * c.unit, y: c.zero.y + p.y * c.unit)
    }

    func place(_ r: CGRect, _ map: ScreenMap) -> CGRect {
        let a = place(r.origin, map), b = place(CGPoint(x: r.maxX, y: r.maxY), map)
        return CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)
    }

    var sketching: Bool { canvas != nil || openBoard != nil }

    /// Shapes with no canvas of their own carry on with the picture already on show, in the coordinates it was drawn in.
    /// Without this, a move in a game or “add a hat” would land wherever those numbers happen to be on the screen.
    func resume(_ points: [CGPoint]) {
        guard canvas == nil, !drawingBoard, !points.isEmpty else { return }
        func fits(_ w: CGFloat, _ h: CGFloat) -> Bool { points.allSatisfy { $0.x > -40 && $0.y > -40 && $0.x < w + 40 && $0.y < h + 40 } }
        if let s = model.sketches.last { if fits(400, 400) { canvas = s } }
        else if model.board != nil, fits(Board.units.width, Board.units.height) { drawingBoard = true }
    }

    /// A new request begins: what is on show now is finished, but can still be added to.
    func settle() { for i in model.sketches.indices { model.sketches[i].settled = true } }

    /// What the model needs to know about its own drawings, which are not in the map.
    var shown: String? {
        if let s = model.sketches.last { return OnShow.sketch(s.name) }
        if let b = model.board { return OnShow.board(b.title, steps: steps?.0 ?? [], notes: b.notes) }
        if let p = model.pins.values.first(where: { !$0.points.isEmpty }) { return OnShow.list(p.text, p.points, place: p.place.rawValue) }
        return nil
    }

    /// The diagram being drawn. Until it is finished, points are measured on it.
    private var openBoard: Board? { drawingBoard ? model.board : nil }
    private var drawingBoard = false

    /// Tidies up: a picture that ran over its edges, or huddles in a corner, is fitted to its canvas.
    /// Returns false if nothing was drawn on it.
    @discardableResult func endSketch() -> Bool {
        guard var c = canvas else { return endBoard() }
        canvas = nil
        defer {
            // A margin, so the picture never touches the edge of its paper or the close button.
            if let i = model.sketches.firstIndex(where: { $0.id == c.id }) {
                let r = c.canvas.insetBy(dx: -14, dy: -14)
                model.sketches[i].zero = c.zero
                model.sketches[i].unit = c.unit
                model.sketches[i].rect = CGRect(x: r.minX, y: r.minY - 14, width: r.width, height: r.height + 14)
            }
        }
        let mine = model.marks.indices.filter { model.marks[$0].sketch == c.id }
        guard let first = mine.first else { model.sketches.removeAll { $0.id == c.id }; return false }
        let all = mine.dropFirst().reduce(model.marks[first].rect) { $0.union(model.marks[$1].rect) }
        let space = c.canvas.insetBy(dx: c.canvas.width * 0.07, dy: c.canvas.height * 0.07)
        guard all.width > 1, all.height > 1 else { return true }
        let k = min(1.6, space.width / all.width, space.height / all.height)
        guard !c.canvas.insetBy(dx: 4, dy: 4).contains(all) || k > 1.2 else { return true }
        func move(_ p: CGPoint) -> CGPoint { CGPoint(x: space.midX + (p.x - all.midX) * k, y: space.midY + (p.y - all.midY) * k) }
        c.zero = move(c.zero)
        c.unit *= k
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

    /// Looks at what is behind some words, to choose how they are shown.
    private func tone(_ r: CGRect, _ clutter: Clutter?) -> Tone {
        Tone(light: suits(dark: r, clutter), bare: clutter.map { $0.share(r.insetBy(dx: -3, dy: -3)) < 0.02 && abs($0.light(r) - 0.5) > 0.22 } ?? false)
    }

    /// Chooses how everything is shown from one picture of the screen. Only the previews need this.
    func suit(all clutter: Clutter?) {
        for i in model.marks.indices { let m = model.marks[i]; model.marks[i].tone = tone(m.label.map { $0.offsetBy(dx: m.rect.minX, dy: m.rect.minY) } ?? m.rect, clutter) }
        for (name, pin) in model.pins { model.pins[name]?.tone = tone(pin.rect, clutter) }
    }

    private func suit(mark id: UUID) {
        guard let m = model.marks.first(where: { $0.id == id }) else { return }
        let screen = Displays.holding(m.rect.width > 0 ? m.rect : m.rect.insetBy(dx: -1, dy: -1)), all = CGDisplayBounds(screen)
        func spot(_ m: Mark) -> CGRect { m.label.map { $0.offsetBy(dx: m.rect.minX, dy: m.rect.minY) } ?? m.rect.offsetBy(dx: 0, dy: -30) }
        if let i = model.marks.firstIndex(where: { $0.id == id }) { model.marks[i].tone = tone(spot(m), nil) }
        Task {
            guard let clutter = await look(at: screen, all), let i = model.marks.firstIndex(where: { $0.id == id }) else { return }
            model.marks[i].tone = tone(spot(model.marks[i]), clutter)
        }
    }

    private func suit(pin name: String) {
        guard let p = model.pins[name] else { return }
        let screen = Displays.holding(p.rect), all = CGDisplayBounds(screen)
        model.pins[name]?.tone = tone(p.rect, nil)
        Task {
            guard let clutter = await look(at: screen, all), let now = model.pins[name] else { return }
            model.pins[name]?.tone = tone(now.rect, clutter)
        }
    }

    // MARK: Drawing

    func add(_ kind: MarkKind, at rect: CGRect, anchor: Int?, text: String, seen: CFAbsoluteTime? = nil) {
        // A note on something already circled becomes that drawing's label.
        if kind == .note, let anchor, let i = model.marks.lastIndex(where: { $0.anchor == anchor && $0.text.isEmpty }) {
            model.marks[i].text = text
            model.marks[i].label = room(for: model.marks[i])
            suit(mark: model.marks[i].id)
            return
        }
        // Each person or control wears one badge at a time.
        if kind == .tag, let anchor { model.marks.removeAll { $0.kind == .tag && $0.anchor == anchor } }
        var mark = Mark(kind: kind, rect: rect, text: text, color: pen, background: paper, anchor: anchor, width: width)
        mark.scale = Words.scale(bounds(rect).width)
        mark.sketch = canvas?.id ?? openBoard?.id
        if let canvas { mark.width *= canvas.rect.width / 400 }
        if kind == .circle {
            mark.gap = gap(beside: rect)
            if mark.sketch == nil, !teaching, let start = Ring.points(rect, gap: mark.gap).first { mark.delay = travel(to: start) }
        }
        if teaching, mark.sketch == nil, kind.points { step(mark) }
        if !text.isEmpty, ![.tag, .oval, .rect].contains(kind) { mark.label = room(for: mark) }
        model.marks.append(mark)
        if mark.sketch != nil { return }
        if !text.isEmpty { suit(mark: mark.id) }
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
            // The pen set off when it was asked for, so finding it is part of the journey.
            model.marks[i].delay = max(0, model.marks[i].delay - Date().timeIntervalSince(model.marks[i].born))
            model.marks[i].born = Date()
        }
    }

    // MARK: Finding room for words

    /// How far it is to the nearest control above or below.
    private func gap(beside r: CGRect) -> CGFloat? {
        controls.filter { $0.maxX > r.minX + 2 && $0.minX < r.maxX - 2 }
            .compactMap { c in c.minY >= r.maxY - 2 ? c.minY - r.maxY : c.maxY <= r.minY + 2 ? r.minY - c.maxY : nil }.min().map { max(0, $0) }
    }

    private func bounds(_ r: CGRect) -> CGRect {
        CGDisplayBounds(Displays.holding(r.width > 0 ? r : r.insetBy(dx: -1, dy: -1)))
    }

    /// Every piece of text already on show, plus the lines and outlines words should not cross.
    private func taken(except id: UUID) -> [CGRect] {
        model.steps.map(\.rect) + model.marks.filter { $0.id != id && !$0.hidden }.flatMap { m -> [CGRect] in
            var out: [CGRect] = []
            if let l = m.label { out.append(l.offsetBy(dx: m.rect.minX, dy: m.rect.minY)) }
            if m.kind == nil, !m.filled { out += Layout.trail(m.points, width: m.width) }
            if let k = m.kind, k.points, k != .highlight { out.append(m.reach) }
            if m.kind == .rect || m.kind == .oval, !m.text.isEmpty { out.append(m.rect) }
            return out
        }
    }

    private func room(for m: Mark) -> CGRect {
        let size = Words.size(m.text, m.kind == .write ? .write : .note, m.scale), r = m.rect, screen = bounds(r)
        let area = m.kind == .write || m.kind == .note ? m.sketch == nil ? screen : model.board.map { $0.inside.insetBy(dx: -14, dy: -14) } ?? screen : screen
        let wanted: CGPoint
        switch m.kind {
        case .write, .note: wanted = m.anchor == nil ? r.origin : CGPoint(x: r.minX, y: r.maxY + 8)
        case .arrow:
            let tail = Arrow.ends(r, in: screen).tail
            wanted = CGPoint(x: tail.x - size.width / 2, y: tail.y < r.midY ? tail.y - size.height - 6 : tail.y + 6)
        default:
            let all = m.reach, out = m.kind == .circle ? CGFloat(8) : 20
            wanted = CGPoint(x: r.midX - size.width / 2, y: all.minY - out - size.height > screen.minY + 30 ? all.minY - out - size.height : all.maxY + out)
        }
        let own = m.kind?.points == true ? [m.reach.insetBy(dx: m.kind == .circle ? -3 : -10, dy: m.kind == .circle ? -3 : -10)] : []
        return Layout.place(size, at: wanted, in: area, avoiding: taken(except: m.id) + own).offsetBy(dx: -r.minX, dy: -r.minY)
    }

    private var steps: (names: [String], kind: Steps)?
    private var boardClutter: Clutter?
    private var boardNear = CGRect.zero

    /// A small figure beside what is being talked about. A new one starts clean.
    func board(_ title: String, in window: CGRect) async {
        let screen = Displays.holding(window), bounds = CGDisplayBounds(screen)
        board(title, in: window, on: bounds, await look(at: screen, bounds))
    }

    func board(_ title: String, in window: CGRect, on bounds: CGRect, _ clutter: Clutter?) {
        let near = subject ?? CGRect(x: window.midX, y: window.midY, width: 0, height: 0)
        // The same board written again stays where it is.
        let old = model.board.flatMap { !title.isEmpty && $0.title.lowercased() == title.lowercased() ? $0.area : nil }, beside = boardNear
        clear()
        boardClutter = clutter
        boardNear = old == nil ? near : beside
        let k = Words.scale(bounds.width)
        var b = Board(title: title, area: old ?? .zero, inside: .zero, scale: k)
        b.unit = 0.9 * k
        model.board = b
        drawingBoard = true
        pen = Palette.clay
        paper = nil
        fit(CGSize(width: Board.units.width * b.unit, height: Board.units.height * b.unit), on: bounds)
        // Dark paper on a dark screen, so it does not glare.
        model.board?.dark = !suits(dark: model.board!.area, clutter)
        subject = model.board?.area
    }

    /// Gives the figure room for a drawing of this size, moving it as little as possible.
    private func fit(_ content: CGSize, on bounds: CGRect) {
        guard var b = model.board else { return }
        let size = b.size(content)
        // Everything else on the screen, but not this figure's own parts, or it would run away from itself.
        let own = Set(model.marks.filter { $0.sketch == b.id }.map(\.id)), kept = model.marks
        model.marks.removeAll { own.contains($0.id) }
        model.board = nil
        subject = nil
        let others = solid().filter { $0 != boardNear }
        model.marks = kept
        b.area = Layout.settle(size, near: boardNear, in: visible(bounds), solid: others + (boardNear.width > 0 ? [boardNear] : []),
                               clutter: boardClutter, current: b.area.width > 0 ? CGRect(origin: b.area.origin, size: size) : nil, tidy: 3)
        b.inside = CGRect(x: b.area.midX - content.width / 2, y: b.area.minY + b.top, width: content.width, height: content.height)
        b.zero = b.inside.origin
        model.board = b
        subject = b.area
    }

    /// Trims the paper to what was drawn. Returns false if there was nothing.
    private func endBoard() -> Bool {
        guard drawingBoard, var b = model.board else { return true }
        drawingBoard = false
        let mine = model.marks.filter { $0.sketch == b.id }
        guard !mine.isEmpty else {
            if b.notes.isEmpty { model.board = nil; return false }
            fit(CGSize(width: 0, height: 0), on: self.bounds(b.area))
            return true
        }
        defer { subject = model.board?.area; reseat() }
        guard steps == nil else { return true }
        let all = mine.map { m in m.label.map { m.rect.union($0.offsetBy(dx: m.rect.minX, dy: m.rect.minY)) } ?? m.rect }.reduce(CGRect.null) { $0.union($1) }.insetBy(dx: -4, dy: -4)
        let size = b.size(all.size), room = visible(self.bounds(b.area)).insetBy(dx: 12, dy: 12)
        b.area = CGRect(x: all.midX - size.width / 2, y: all.minY - b.top, width: size.width, height: size.height)
        b.inside = all
        let dx = max(0, room.minX - b.area.minX) - max(0, b.area.maxX - room.maxX), dy = max(0, room.minY - b.area.minY) - max(0, b.area.maxY - room.maxY)
        b.area = b.area.offsetBy(dx: dx, dy: dy)
        b.inside = b.inside.offsetBy(dx: dx, dy: dy)
        b.zero = CGPoint(x: b.zero.x + dx, y: b.zero.y + dy)
        for i in model.marks.indices where model.marks[i].sketch == b.id {
            model.marks[i].rect = model.marks[i].rect.offsetBy(dx: dx, dy: dy)
            model.marks[i].points = model.marks[i].points.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }
        }
        model.board = b
        return true
    }

    /// Steps with arrows between them. The app decides where everything goes. Needs a board.
    func flow(_ names: [String], _ kind: Steps) {
        guard let b = model.board else { return }
        drawingBoard = true
        model.marks.removeAll { $0.sketch == b.id }
        steps = (names, kind)
        // Step, line, step, line. A long one goes quicker, so it is never waited for.
        let wave = min(0.2, 1.6 / Double(max(1, names.count)))
        for (i, name) in names.enumerated() {
            var m = Mark(kind: .rect, rect: .zero, text: name, color: pen)
            m.step = i
            m.delay = 0.1 + wave * Double(i)
            m.scale = b.scale
            m.sketch = b.id
            model.marks.append(m)
        }
        for i in 0..<(kind == .cycle ? names.count : names.count - 1) {
            var m = Mark(kind: nil, rect: .zero, color: Palette.quiet, width: kind == .tree ? 1.8 : 3.4 * b.scale)
            m.step = 100 + i
            m.delay = 0.25 + wave * Double(i)
            m.pointed = kind != .tree
            m.sketch = b.id
            model.marks.append(m)
        }
        fitSteps()
        reseat()
        if let r = model.marks.first(where: { $0.sketch == b.id && $0.step == 0 })?.rect, r.width > 0 {
            let wait = travel(to: CGPoint(x: r.midX, y: r.minY))
            for i in model.marks.indices where model.marks[i].sketch == b.id { model.marks[i].delay += wait }
        }
    }

    /// Starts whatever fills the board afresh, with room for it.
    private func fill(_ size: CGSize) -> Board? {
        guard let b = model.board else { return nil }
        drawingBoard = true
        steps = nil
        model.marks.removeAll { $0.sketch == b.id }
        fit(size, on: bounds(b.area))
        return model.board
    }

    private func put(_ m: Mark, on b: Board) {
        var m = m
        m.sketch = b.id
        model.marks.append(m)
    }

    /// Words centred on a point of the board.
    private func words(_ text: String, _ p: CGPoint, scale: CGFloat, after: Double = 0, carried: CGFloat? = nil, on b: Board) {
        let size = Words.size(text, .note, scale)
        var m = Mark(kind: .note, rect: CGRect(origin: p, size: .zero), text: text, color: pen)
        m.scale = scale
        m.delay = after
        m.carried = carried
        m.label = CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height)
        put(m, on: b)
    }

    /// Figures drawn to scale, each with its value beside it. Needs a board.
    func chart(_ data: [ChartPoint], bars: Bool) {
        guard let k = model.board?.scale, data.count > 1, let b = fill(CGSize(width: 470 * k, height: 250 * k)) else { return }
        let wide = min(54 * k, (b.inside.width - 52 * k) / CGFloat(data.count) * 0.68), foot = bars ? BarPool.foot(wide) : 0
        // Room for the values of what hangs below zero.
        let under = bars && data.contains { $0.value < 0 } ? 20 * k : 0
        let plot = CGRect(x: b.inside.minX + 26 * k, y: b.inside.minY + 30 * k, width: b.inside.width - 52 * k, height: b.inside.height - 66 * k - foot - under)
        let values = data.map(\.value), low = values.min()!, high = values.max()!, spread = high - low
        let bottom = bars ? min(0, low) : spread == 0 ? low - 1 : low - spread * 0.12, top = bars ? max(0, high) : spread == 0 ? high + 1 : high
        func y(_ v: Double) -> CGFloat { plot.maxY - plot.height * CGFloat((v - bottom) / max(top - bottom, .leastNonzeroMagnitude)) }
        // Years are spaced by how far apart they are.
        let years = data.compactMap { Double($0.label) }, timed = !bars && years.count == data.count && zip(years, years.dropFirst()).allSatisfy(<)
        let each = plot.width / CGFloat(data.count)
        let xs = data.indices.map { i in
            bars ? plot.minX + each * (CGFloat(i) + 0.5) : timed ? plot.minX + plot.width * CGFloat((years[i] - years[0]) / (years.last! - years[0]))
                : plot.minX + plot.width * CGFloat(i) / CGFloat(data.count - 1)
        }
        // The base lies just under zero, so what is below zero hangs from the far side of it.
        let points = data.indices.map { CGPoint(x: xs[$0], y: y(values[$0]) + (values[$0] < 0 ? foot : 0)) }, base = bars ? y(0) : plot.maxY
        if !bars { put(Mark(kind: nil, rect: CGRect(x: b.inside.minX, y: base, width: b.inside.width, height: 0),
                 points: [CGPoint(x: b.inside.minX, y: base), CGPoint(x: b.inside.maxX, y: base)], color: Palette.quiet, width: 1.2), on: b) }
        // When the pen reaches each point of a line.
        var gone = [CGFloat(0)]
        for (p, q) in zip(points, points.dropFirst()) { gone.append(gone.last! + hypot(q.x - p.x, q.y - p.y)) }
        let passing = gone.map { g in (0...100).map { Double($0) / 100 }.first { Wet.pen($0) >= Double(g / max(1, gone.last!)) - 0.001 }! * MarkView.chartTime }
        if bars {
            let ys = points.map(\.y) + [base, base + foot]
            var all = Mark(kind: nil, rect: CGRect(x: plot.minX, y: ys.min()!, width: plot.width, height: ys.max()! - ys.min()!),
                           points: points + [CGPoint(x: plot.minX, y: base)], color: pen, width: wide)
            all.pool = true
            put(all, on: b)
        } else {
            var line = Mark(kind: nil, rect: CGRect(x: plot.minX, y: plot.minY, width: plot.width, height: plot.height), points: points, color: pen, width: 3.4 * k)
            line.straight = true
            put(line, on: b)
            for (p, after) in zip(points, passing) {
                var dot = Mark(kind: nil, rect: CGRect(x: p.x, y: p.y, width: 0, height: 0), points: [p], color: pen, width: 9.5 * k)
                dot.dot = true
                dot.delay = after
                put(dot, on: b)
            }
        }
        // Values go above a point, or under it at the bottom of a dip. Names go along the bottom, as many as fit.
        var used: [CGRect] = []
        let small = 0.86 * k, trail = bars ? [] : Layout.trail(points, width: 3)
        for (i, d) in data.enumerated() {
            let size = Words.size(d.text, .note, small), p = points[i]
            let dip = bars ? values[i] < 0 : i > 0 && i < data.count - 1 && values[i] < values[i - 1] && values[i] < values[i + 1]
            let beside = size.width / 2 + 2 * k, up = dip ? 1.0 : -1.0
            let spots = [CGPoint(x: p.x, y: p.y + up * 17 * k), CGPoint(x: p.x, y: p.y - up * 17 * k), CGPoint(x: p.x + beside, y: p.y - 9 * k), CGPoint(x: p.x - beside, y: p.y - 9 * k)]
            func box(_ c: CGPoint) -> CGRect { CGRect(x: c.x - size.width / 2 + 6, y: c.y - size.height / 2 + 4, width: size.width - 12, height: size.height - 8) }
            let free = spots.prefix(bars ? 2 : 4).filter { s in !used.contains { $0.intersects(box(s)) } && (box(s).maxY < base || bars) }
            guard let spot = free.first(where: { s in !trail.contains { $0.intersects(box(s)) } }) ?? free.first else { continue }
            used.append(box(spot))
            words(d.text, spot, scale: small, after: 0.2 + (bars ? BarPool.gap * Double(i) : passing[i]), carried: bars ? base + (dip ? foot : 0) - p.y : nil, on: b)
        }
        var named: [CGRect] = []
        for i in [data.count - 1] + Array(0..<data.count - 1) {
            let size = Words.size(data[i].label, .note, small)
            let r = CGRect(x: xs[i] - size.width / 2 + 7, y: 0, width: size.width - 14, height: 1)
            if named.contains(where: { $0.insetBy(dx: -4, dy: 0).intersects(r) }) { continue }
            named.append(r)
            words(data[i].label, CGPoint(x: xs[i], y: plot.maxY + foot + under + 18 * k), scale: small, on: b)
        }
    }

    /// Rows of squares: noughts and crosses, or a small table. The app keeps everything inside its square. Needs a board.
    func cells(_ rows: [[String]]) {
        let across = rows.map(\.count).max() ?? 0
        guard let k = model.board?.scale, across > 0 else { return }
        let game = rows.joined().allSatisfy { $0.count <= 2 }
        let widest = rows.joined().map { Words.size($0, .note, k).width }.max() ?? 0
        let tallest = rows.joined().map { Words.size($0, .note, k).height }.max() ?? 0
        let square = (across > 5 || rows.count > 5 ? 44 : 78) * k, w = game ? square : widest + 14 * k, h = game ? square : tallest + 10 * k
        guard let b = fill(CGSize(width: w * CGFloat(across), height: h * CGFloat(rows.count))) else { return }
        func line(_ from: CGPoint, _ to: CGPoint, _ color: RGB, _ width: Double) {
            put(Mark(kind: nil, rect: CGRect(x: min(from.x, to.x), y: min(from.y, to.y), width: abs(from.x - to.x), height: abs(from.y - to.y)), points: [from, to], color: color, width: width), on: b)
        }
        let a = b.inside
        for i in 1..<rows.count { let y = a.minY + h * CGFloat(i); line(CGPoint(x: a.minX, y: y), CGPoint(x: a.maxX, y: y), Palette.quiet, game ? 2 : 1) }
        if game, across > 1 { for i in 1..<across { let x = a.minX + w * CGFloat(i); line(CGPoint(x: x, y: a.minY), CGPoint(x: x, y: a.maxY), Palette.quiet, 2) } }
        for (r, row) in rows.enumerated() {
            for (c, text) in row.enumerated() where !text.isEmpty {
                let cell = CGRect(x: a.minX + w * CGFloat(c), y: a.minY + h * CGFloat(r), width: w, height: h), i = cell.insetBy(dx: w * 0.27, dy: h * 0.27)
                switch game ? text.uppercased() : "" {
                case "X":
                    line(CGPoint(x: i.minX, y: i.minY), CGPoint(x: i.maxX, y: i.maxY), b.ink, 4 * k)
                    line(CGPoint(x: i.maxX, y: i.minY), CGPoint(x: i.minX, y: i.maxY), b.ink, 4 * k)
                case "O":
                    let ring = (0...28).map { n in let t = Double(n) / 28 * 2 * .pi; return CGPoint(x: i.midX + cos(t) * i.width / 2, y: i.midY + sin(t) * i.height / 2) }
                    put(Mark(kind: nil, rect: i, points: ring, color: Palette.clay, width: 4 * k), on: b)
                default: words(text, CGPoint(x: cell.midX, y: cell.midY), scale: game ? k * 1.5 : k, on: b)
                }
            }
        }
        // Keeps the outer squares whole when only a few are filled.
        var edge = Mark(kind: .rect, rect: a, color: Palette.quiet)
        edge.hidden = true
        put(edge, on: b)
    }

    /// The way round the outside from one step of a cycle to the next, on the oval that runs through them all.
    private static func round(from a: CGRect, to b: CGRect, about m: CGPoint, of all: [CGRect], gap: CGFloat) -> [CGPoint]? {
        let rx = max(1, all.map { abs($0.midX - m.x) }.max() ?? 1), ry = max(1, all.map { abs($0.midY - m.y) }.max() ?? 1)
        func polar(_ r: CGRect) -> (a: Double, r: Double) { let x = (r.midX - m.x) / rx, y = (r.midY - m.y) / ry; return (atan2(y, x), hypot(x, y)) }
        let s = polar(a), e = polar(b)
        var sweep = e.a - s.a
        while sweep <= 0.01 { sweep += 2 * .pi }
        let start = a.insetBy(dx: -2, dy: -2), end = b.insetBy(dx: -gap, dy: -gap)
        let path = (0...60).map { i -> CGPoint in
            let u = Double(i) / 60, at = s.a + sweep * u, r = s.r + (e.r - s.r) * u
            return CGPoint(x: m.x + cos(at) * r * rx, y: m.y + sin(at) * r * ry)
        }.filter { !start.contains($0) && !end.contains($0) }
        return path.count > 5 ? path : nil
    }

    private func fitSteps() {
        guard let steps, let b = model.board else { return }
        let k = b.scale, n = steps.names.count, screen = bounds(b.area)
        let font = Words.serif(16 * k, .semibold)
        let words = steps.names.map { Words.room($0, font, within: 190 * k).width }.max() ?? 0
        // Never narrower than the longest word, so words are not broken.
        let longest = steps.names.flatMap { $0.split(separator: " ") }.map { Words.room(String($0), font, within: 900).width }.max() ?? 0
        let w = max(longest + 36 * k, min(226 * k, max(120 * k, words + 36 * k))), h = 46 * k
        var boxes: [CGRect]
        if steps.kind == .tree {
            let gap = 22 * k, each = max(longest + 34 * k, min(w, 140 * k)), across = n - 1 > 5 ? (n + 0) / 2 : n - 1
            let wide = CGFloat(across) * (each + gap) - gap, rows = (n - 2) / across + 1
            fit(CGSize(width: max(wide, w), height: 52 * k * CGFloat(rows + 1) + 48 * k + 14 * k * CGFloat(rows - 1)), on: screen)
            let area = model.board!.inside
            boxes = [CGRect(x: area.midX - w / 2, y: area.minY, width: w, height: 52 * k)] + (0..<n - 1).map { i in
                let row = i / across, inRow = min(across, n - 1 - row * across), start = area.midX - (CGFloat(inRow) * (each + gap) - gap) / 2
                return CGRect(x: start + CGFloat(i % across) * (each + gap), y: area.minY + 100 * k + CGFloat(row) * 66 * k, width: each, height: 52 * k)
            }
        } else if steps.kind == .cycle {
            let across = min(w, 200 * k)
            let size = CGSize(width: max(across * 3.4, (n > 5 ? 500 : 420) * k), height: (n > 5 ? 330 : n > 3 ? 270 : 210) * k)
            fit(size, on: screen)
            boxes = Layout.cycle(n, in: model.board!.inside, scale: k)
            // Wide enough for the words, without leaving the sheet.
            let area = model.board!.inside
            boxes = boxes.map { b in
                let wide = max(b.width, min(across, longest + 34 * k)), x = min(max(b.midX - wide / 2, area.minX), area.maxX - wide)
                return CGRect(x: x, y: b.minY, width: wide, height: b.height)
            }
        } else if n < 4 || n > 9 {
            let gap = 44 * k, each = max(longest + 34 * k, min(w, 160 * k)), lines = n > 9 ? 2 : 1, line = (n + lines - 1) / lines
            fit(CGSize(width: CGFloat(line) * (each + gap) - gap, height: lines == 1 ? 56 * k : 180 * k), on: screen)
            let area = model.board!.inside
            boxes = lines == 1 ? (0..<n).map { CGRect(x: area.minX + CGFloat($0) * (each + gap), y: area.minY, width: each, height: 56 * k) } : Layout.flow(n, in: area, scale: k)
        } else {
            // A list of steps reads best going down, and takes less of the screen.
            let gap = 28 * k
            fit(CGSize(width: w, height: CGFloat(n) * (h + gap) - gap), on: screen)
            let area = model.board!.inside
            boxes = (0..<n).map { CGRect(x: area.minX, y: area.minY + CGFloat($0) * (h + gap), width: w, height: h) }
        }
        let middle = CGPoint(x: model.board!.inside.midX, y: model.board!.inside.midY)
        for i in model.marks.indices {
            guard let s = model.marks[i].step else { continue }
            if s < 100 { model.marks[i].rect = boxes[s]; continue }
            if steps.kind == .tree {
                // Right angles from one shared line, like a family tree.
                let top = boxes[0], under = boxes[s - 99], y = top.maxY + 24 * k
                model.marks[i].points = [CGPoint(x: top.midX, y: top.maxY + 1), CGPoint(x: top.midX, y: y), CGPoint(x: under.midX, y: y), CGPoint(x: under.midX, y: under.minY - 1)]
                model.marks[i].rect = CGRect(x: min(top.midX, under.midX), y: top.maxY, width: abs(top.midX - under.midX), height: under.minY - top.maxY)
                continue
            }
            let a = boxes[s - 100], b = boxes[(s - 99) % n]
            let from = Layout.edge(of: a, towards: CGPoint(x: b.midX, y: b.midY), gap: 2), to = Layout.edge(of: b, towards: CGPoint(x: a.midX, y: a.midY), gap: 6 * k)
            model.marks[i].points = [from, to]
            if steps.kind == .cycle {
                model.marks[i].points = Self.round(from: a, to: b, about: middle, of: boxes, gap: 6 * k) ?? [from, to]
            }
            let all = model.marks[i].points.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
            model.marks[i].rect = all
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
        // With a diagram, the points go under it rather than somewhere else on the screen.
        if model.board != nil {
            // A list with the same heading as its board needs it only once.
            model.board?.noteTitle = lines[0].lowercased() == model.board?.title.lowercased() ? "" : lines[0]
            model.board?.notes = Array(lines.dropFirst())
            drawingBoard = true
            if steps != nil { fitSteps() }
            return
        }
        let name = "card \(place.rawValue)"
        model.pins[name] = Pin(place: place, text: lines[0], points: Array(lines.dropFirst()), color: pen, area: area, background: paper)
        suit(pin: name)
        reseat()
    }

    /// An arrow between two shapes, touching the outline of each.
    func connect(_ a: CGRect, _ b: CGRect, _ text: String) {
        let a = snap(a), b = snap(b)
        let from = Layout.edge(of: a, towards: CGPoint(x: b.midX, y: b.midY)), to = Layout.edge(of: b, towards: CGPoint(x: a.midX, y: a.midY))
        let box = CGRect(x: min(from.x, to.x), y: min(from.y, to.y), width: abs(from.x - to.x), height: abs(from.y - to.y))
        var m = Mark(kind: nil, rect: box, points: [from, to], text: text, color: pen, background: paper, width: openBoard == nil ? max(2.5, width) : 3.2)
        m.sketch = openBoard?.id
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
        let id = model.pins[name]?.tone
        model.pins[name] = text.isEmpty ? nil : Pin(place: place, text: text, color: pen, area: area, background: paper, tone: id ?? Tone())
        if !text.isEmpty { suit(pin: name) }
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
        suit(pin: key)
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
        m.sketch = canvas?.id ?? openBoard?.id
        if let canvas { m.width *= canvas.rect.width / 400 }
        model.marks.append(m)
        if m.sketch == nil { reseat() }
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
        // Numbers stay between one step and the next.
        for i in model.steps.indices where model.steps[i].passed == nil { model.steps[i].point = place(of: model.steps[i]) }
        if let m = model.marks.last(where: { $0.kind == .circle && $0.sketch == nil && !$0.hidden }) {
            let points = Ring.points(m.rect, gap: m.gap)
            if play(.wiped(points, m.color, m.width)) != nil, let end = points.last { left = (end, m.color, m.width, Date()) }
        }
        model.marks = []
        model.grid = nil
        model.numbers = []
        model.pins = [:]
        model.board = nil
        model.sketches = []
        canvas = nil
        steps = nil
        drawingBoard = false
        boardClutter = nil
        pen = Palette.clay
        paper = nil
        trackers = [:]
        width = 3
        model.big = nil
        model.pointer = nil
        model.hovered = nil
        setClickable(false)
        follow?.invalidate()
        follow = nil
    }

    /// Development only: anything else that has been drawn and takes up room.
    var extent: [CGRect] { [] }
    func clearNumbers() { if !model.numbers.isEmpty { model.numbers = [] } }
    var isEmpty: Bool { model.marks.isEmpty && model.board == nil && model.pins.isEmpty }

    func remove(_ id: UUID) {
        if model.bubble?.id == id { talking?.cancel(); talking = nil; waiting = []; withAnimation(.easeOut(duration: 0.15)) { model.bubble = nil } }
        if let r = closable.first(where: { $0.0 == id })?.1 { play(.closed(r, small: true)) }
        model.marks.removeAll { $0.id == id || $0.sketch == id }
        model.sketches.removeAll { $0.id == id }
        for (name, pin) in model.pins where pin.id == id { model.pins[name] = nil }
        if model.board?.id == id { model.board = nil; steps = nil; drawingBoard = false }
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
    private func isFree(_ m: Mark) -> Bool { m.kind?.points == true && m.sketch == nil && m.anchor.flatMap(ax.element) == nil }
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
        guard !model.marks.isEmpty || !model.sketches.isEmpty || !model.pins.isEmpty || model.board != nil || model.bubble != nil, let p = CGEvent(source: nil)?.location else { return }
        if let b = model.bubble, b.rect.insetBy(dx: -10, dy: -10).contains(p) {
            if model.hovered != b.id { model.hovered = b.id }
            setClickable(hypot(p.x - b.origin.x - 2, p.y - b.origin.y - 2) < 13)
            return
        }
        // A sketch, a diagram or a card is one thing. Its parts are not removed one by one.
        if let (id, r) = closable.last(where: { $0.1.contains(p) }) {
            let over = Self.corner(r).insetBy(dx: -7, dy: -7).contains(p)
            if model.hovered != (over ? id : nil) { model.hovered = over ? id : nil }
            setClickable(over)
            return
        }
        let hit = model.marks.last { !$0.hidden && $0.sketch == nil && $0.reach.insetBy(dx: -26, dy: -26).contains(p) }
        if model.hovered != hit?.id { model.hovered = hit?.id }
        setClickable(hit.map { Self.closeButton($0.reach).insetBy(dx: -4, dy: -4).contains(p) } ?? false)
    }

    private var closable: [(UUID, CGRect)] {
        model.pins.values.map { ($0.id, $0.rect) } + (model.board.map { [($0.id, $0.area)] } ?? []) + model.sketches.map { ($0.id, $0.rect) }
    }

    /// Where the close button of a card, a sketch or a diagram is.
    static func corner(_ r: CGRect) -> CGRect { CGRect(x: r.maxX - 32, y: r.minY + 10, width: 22, height: 22) }

    private func setClickable(_ on: Bool) {
        for w in windows where w.ignoresMouseEvents == on { w.ignoresMouseEvents = !on }
    }

    static func closeButton(_ r: CGRect) -> CGRect { CGRect(x: max(6, r.minX - 26), y: max(6, r.minY - 26), width: 22, height: 22) }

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

    private func close(_ id: UUID, _ r: CGRect, _ ink: RGB) -> some View {
        let b = local(Overlay.corner(r))
        return CloseButton(ink: ink, hovered: model.hovered == id) { remove(id) }.position(x: b.midX, y: b.midY)
    }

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
                    Paper(color: Palette.ivory, radius: 20).frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY).transition(.opacity)
                }
            }
            ForEach(model.marks.filter { !$0.hidden }) { m in
                MarkView(mark: m, rect: local(m.rect), points: m.points.map(local), bounds: size,
                         place: m.sketch == nil ? .screen : m.sketch == model.board?.id ? .board(dark: model.board!.dark) : .sketch, animate: animate)
            }
            ForEach(model.marks.filter { !$0.hidden && $0.sketch == nil && $0.id == model.hovered }) { m in
                let b = local(Overlay.closeButton(m.reach))
                CloseButton(ink: Palette.ivory, hovered: true, label: "Remove drawing") { remove(m.id) }
                    .background(Color(Palette.night), in: Circle()).position(x: b.midX, y: b.midY)
            }
            ForEach(model.sketches) { s in if here(s.rect) { close(s.id, s.rect, Palette.ink) } }
            if let b = model.board, here(b.area) { close(b.id, b.area, b.ink) }
            ForEach(model.pins.sorted { $0.key < $1.key }, id: \.key) { _, pin in
                if here(pin.rect) {
                    PinView(pin: pin, rect: local(pin.rect)).transition(.opacity)
                    close(pin.id, pin.rect, Palette.ivory.readable(on: pin.background ?? pin.tone.plate))
                }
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
            ForEach(model.steps) { s in
                let m = model.marks.first { $0.id == s.mark }
                if here(s.rect), m?.hidden != true {
                    let by = s.passed == nil ? m.map { CGVector(dx: $0.rect.minX - s.target.minX, dy: $0.rect.minY - s.target.minY) } ?? .zero : .zero
                    StepDropView(drop: s, point: local(CGPoint(x: s.point.x + by.dx, y: s.point.y + by.dy)), from: s.from.map(local), animate: animate)
                }
            }
            if let s = model.spoken, here(s.beside) {
                SpokenView(spoken: s, level: model.level, animate: animate).offset(x: s.rect.minX - origin.x, y: s.rect.minY - origin.y)
            }
            ForEach(model.splashes) { s in
                let r = local(s.area)
                SplashView(splash: s, animate: animate).offset(x: r.minX, y: r.minY)
            }
            if let p = model.pointer {
                let q = local(p)
                PointerView().position(x: q.x + 18, y: q.y + 18)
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

struct BigView: View {
    let text: String
    let area: CGRect
    let animate: Bool
    let color: RGB
    let background: RGB?
    @State private var shown = false
    var body: some View {
        let size = min(120, max(40, area.width / CGFloat(max(4, text.count)) * 1.25))
        Text(text).font(Font(Words.serif(size, .semibold))).foregroundStyle(Color(background.map { color.readable(on: $0) } ?? .paper))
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
        // The tip sits exactly on the spot.
        let k: CGFloat = 0.38, shape = Path(Emblem.front).applying(CGAffineTransform(scaleX: k, y: k))
        shape.fill(Palette.accent).overlay(shape.stroke(.white, lineWidth: 1.6)).frame(width: 38, height: 38, alignment: .topLeading)
            .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
    }
}
