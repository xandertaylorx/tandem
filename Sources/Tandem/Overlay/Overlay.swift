import AppKit
import SwiftUI
import TandemCore

struct Mark: Identifiable, Equatable {
    let id = UUID()
    var kind: MarkKind?
    var rect: CGRect
    var points: [CGPoint] = []
    var text = ""
    var color: Color
    var background: Color?
    /// The control this drawing belongs to. It follows the control as the page scrolls.
    var anchor: Int?
    var hidden = false
    var width = 4.0
}

/// A card that stays put until it is changed, such as a scoreboard.
struct Pin: Equatable { var place: PinPlace; var text: String; var color: Color; var area: CGRect; var until: Date?; var background: Color? }
struct Big: Equatable { let id = UUID(); var text: String; var area: CGRect; var color: Color; var background: Color? }

struct NumberTag: Identifiable { let id: Int; let point: CGPoint }

/// Everything Tandem draws on top of the screen. Positions are in global top-left coordinates.
@MainActor
final class OverlayModel: ObservableObject {
    @Published var marks: [Mark] = []
    @Published var numbers: [NumberTag] = []
    @Published var grid: CGRect?
    @Published var pins: [String: Pin] = [:]
    @Published var big: Big?
    @Published var pointer: CGPoint?
    @Published var travel = 0.0
    @Published var hovered: UUID?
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
    private var pen = Color(red: 1, green: 0.27, blue: 0.23)
    private var paper: Color?
    private var hideBig: Task<Void, Never>?
    private let stream: ScreenStream
    /// What each drawing that is not on a known control is holding on to.
    private var trackers: [UUID: Tracker] = [:]
    private var seenChanges = -1
    var width = 4.0

    init(ax: AXReader, stream: ScreenStream) {
        self.ax = ax
        self.stream = stream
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

    // MARK: Drawing

    func add(_ kind: MarkKind, at rect: CGRect, anchor: Int?, text: String, seen: CFAbsoluteTime? = nil) {
        // A note on something already circled becomes that drawing's label.
        if kind == .note, let anchor, let i = model.marks.lastIndex(where: { $0.anchor == anchor && $0.text.isEmpty }) {
            model.marks[i].text = text
            return
        }
        // Each person or control wears one badge at a time.
        if kind == .tag, let anchor { model.marks.removeAll { $0.kind == .tag && $0.anchor == anchor } }
        model.marks.append(Mark(kind: kind, rect: rect, text: text, color: pen, background: paper, anchor: anchor, width: width))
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

    func pin(_ name: String, _ place: PinPlace, _ text: String, in area: CGRect) {
        model.pins[name] = text.isEmpty ? nil : Pin(place: place, text: text, color: pen, area: area, background: paper)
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

    func line(_ points: [CGPoint]) {
        let xs = points.map(\.x), ys = points.map(\.y)
        let box = CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
        model.marks.append(Mark(kind: nil, rect: box, points: points, color: pen, width: width))
    }

    func color(_ name: String, _ background: String?) -> Bool {
        guard let c = Self.color(name) else { return false }
        pen = c
        paper = background.flatMap(Self.color)
        return true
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
    var isEmpty: Bool { model.marks.isEmpty }

    private func remove(_ id: UUID) {
        model.marks.removeAll { $0.id == id }
        model.hovered = nil
        setClickable(false)
    }

    private static func color(_ name: String) -> Color? {
        let named: [String: Color] = [
            "red": Color(red: 1, green: 0.27, blue: 0.23), "orange": .orange, "yellow": .yellow, "green": .green, "blue": .blue,
            "purple": .purple, "pink": .pink, "white": .white, "black": .black, "gray": .gray, "grey": .gray, "cyan": .cyan,
            "teal": .teal, "mint": .mint, "brown": .brown, "indigo": .indigo,
        ]
        if let c = named[name] { return c }
        let hex = name.hasPrefix("#") ? String(name.dropFirst()) : name
        guard hex.count == 6, let n = UInt32(hex, radix: 16) else { return nil }
        return Color(red: Double(n >> 16) / 255, green: Double(n >> 8 & 255) / 255, blue: Double(n & 255) / 255)
    }

    /// Keeps drawings attached to the controls they point at.
    private func startFollowing() {
        guard follow == nil else { return }
        follow = Timer.scheduledTimer(withTimeInterval: 0.033, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.reposition(); self?.track() }
        }
    }

    /// Not on a known control, and pointing at something rather than free-standing.
    private func isFree(_ m: Mark) -> Bool { m.kind != nil && m.kind != .note && m.kind != .write && m.anchor.flatMap(ax.element) == nil }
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
        guard !model.marks.isEmpty, let p = CGEvent(source: nil)?.location else { return }
        let hit = model.marks.last { !$0.hidden && $0.rect.insetBy(dx: -26, dy: -26).contains(p) }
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func here(_ r: CGRect) -> Bool { CGRect(origin: origin, size: size).contains(CGPoint(x: r.midX, y: r.midY)) }
    private func local(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x - origin.x, y: p.y - origin.y) }
    private func local(_ r: CGRect) -> CGRect { r.offsetBy(dx: -origin.x, dy: -origin.y) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            if let w = model.working, abs(w.minX - origin.x) < 1, abs(w.minY - origin.y) < 1 {
                Rectangle().strokeBorder(Palette.accent.opacity(0.85), lineWidth: 3).transition(.opacity)
            }
            ForEach(model.marks.filter { !$0.hidden }) { m in
                MarkView(mark: m, rect: local(m.rect), points: m.points.map(local), bounds: size, animate: !reduceMotion)
                if model.hovered == m.id {
                    let b = local(Overlay.closeButton(m.rect))
                    Button { remove(m.id) } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 18))
                            .symbolRenderingMode(.palette).foregroundStyle(.white, .black.opacity(0.8))
                    }
                    .buttonStyle(.plain).accessibilityLabel("Remove drawing").position(x: b.midX, y: b.midY)
                }
            }
            ForEach(model.pins.sorted { $0.key < $1.key }, id: \.key) { _, pin in
                if here(pin.area) { PinView(pin: pin, area: local(pin.area)) }
            }
            if let big = model.big, here(big.area) {
                BigView(text: big.text, area: local(big.area), animate: !reduceMotion,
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
            if let p = model.pointer {
                let q = local(p)
                PointerView().position(x: q.x + 9, y: q.y + 11)
                    .animation(model.travel > 0 && !reduceMotion ? .easeInOut(duration: model.travel) : nil, value: model.pointer)
                    .transition(.opacity)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .animation(.easeOut(duration: 0.2), value: model.working)
    }
}

enum Palette { static let accent = Color(red: 1, green: 0.76, blue: 0.2) }

/// Cards drawn over live video need to read against anything.
struct PinView: View {
    let pin: Pin
    let area: CGRect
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
    var body: some View {
        Group {
            if let end = pin.until {
                HStack(spacing: 12) {
                    if !pin.text.isEmpty { Text(pin.text) }
                    Text(timerInterval: min(Date(), end)...end, countsDown: true)
                }
            } else { Text(pin.text) }
        }
            .font(.system(size: 26, weight: .semibold, design: .rounded)).monospacedDigit().multilineTextAlignment(.center)
            .foregroundStyle(pin.background == nil ? Color.white : pin.color).contentTransition(.numericText())
            .padding(.horizontal, 20).padding(.vertical, 11)
            .background(pin.background ?? Color(white: 0.07).opacity(0.88), in: RoundedRectangle(cornerRadius: 18))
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
    let color: Color
    let background: Color?
    @State private var shown = false
    var body: some View {
        let size = min(150, max(44, area.width / CGFloat(max(4, text.count)) * 1.25))
        Text(text).font(.system(size: size, weight: .heavy, design: .rounded)).foregroundStyle(background == nil ? Color.white : color)
            .padding(background == nil ? 0 : 18)
            .background(background ?? .clear, in: RoundedRectangle(cornerRadius: 18))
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

struct MarkView: View {
    let mark: Mark
    let rect: CGRect
    let points: [CGPoint]
    let bounds: CGSize
    let animate: Bool
    @State private var progress: CGFloat = 0

    private var stroke: StrokeStyle { StrokeStyle(lineWidth: mark.width, lineCap: .round, lineJoin: .round) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            switch mark.kind {
            case .circle: ink(Loop(rect: rect.insetBy(dx: -10, dy: -8))); label
            case .box: ink(Path(roundedRect: rect.insetBy(dx: -6, dy: -6), cornerRadius: 8)); label
            case .underline: ink(Path { p in
                p.move(to: CGPoint(x: rect.minX, y: rect.maxY + 4))
                p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.maxY + 3), control: CGPoint(x: rect.midX, y: rect.maxY + 9))
            }); label
            case .highlight:
                RoundedRectangle(cornerRadius: 4).fill(mark.color.opacity(0.35)).frame(width: rect.width + 8, height: rect.height + 6)
                    .position(x: rect.midX, y: rect.midY)
                label
            case .arrow: ink(Arrow(tip: tip, tail: tail)); label
            case .note: card.frame(maxWidth: 320, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                .offset(x: min(rect.minX, bounds.width - 330), y: min(mark.anchor == nil ? rect.minY : rect.maxY + 6, bounds.height - 90))
            case .tag:
                Text(mark.text).font(.system(size: 19, weight: .semibold, design: .rounded)).foregroundStyle(.white).lineLimit(1).fixedSize()
                    .padding(.horizontal, 14).padding(.vertical, 6).background(mark.color, in: Capsule())
                    .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
                    .position(x: rect.midX, y: max(24, rect.minY - (mark.anchor == nil ? 0 : rect.height * 0.35) - 22))
            case .write:
                Handwriting(text: mark.text, color: mark.color, animate: animate)
                    .padding(mark.background == nil ? 0 : 10)
                    .background(mark.background ?? .clear, in: RoundedRectangle(cornerRadius: 8))
                    .shadow(color: .black.opacity(mark.background == nil ? 0.9 : 0), radius: 1)
                    .shadow(color: .black.opacity(mark.background == nil ? 0.55 : 0), radius: 6)
                    .frame(maxWidth: max(200, bounds.width - rect.minX - 20), alignment: .leading)
                    .offset(x: rect.minX, y: rect.minY)
            case nil: ink(Smooth(points: points))
            }
        }
        .opacity(mark.kind == .note || mark.kind == .write || mark.kind == .highlight ? Double(progress) : 1)
        .onAppear { if animate { withAnimation(.easeOut(duration: mark.kind == nil ? min(0.9, 0.2 + Double(points.count) * 0.02) : 0.35)) { progress = 1 } } else { progress = 1 } }
        .accessibilityElement(children: .combine)
    }

    private func ink<S: Shape>(_ s: S) -> some View {
        s.trim(from: 0, to: progress).stroke(mark.color, style: stroke).shadow(color: .black.opacity(0.35), radius: 2, y: 1)
    }

    /// Arrows come from whichever side has more room.
    private var fromLeft: Bool { rect.midX > bounds.width / 2 }
    private var above: Bool { rect.minY > 120 }
    private var tip: CGPoint { CGPoint(x: fromLeft ? rect.minX - 6 : rect.maxX + 6, y: rect.midY) }
    private var tail: CGPoint { CGPoint(x: tip.x + (fromLeft ? -90 : 90), y: tip.y + (above ? -60 : 60)) }

    private var card: some View {
        Text(mark.text).font(.system(size: 15, weight: .semibold)).foregroundStyle(mark.background == nil ? .white : mark.color)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(mark.background ?? Color(white: 0.1).opacity(0.94), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(mark.color, lineWidth: 2))
            .shadow(color: .black.opacity(0.3), radius: 6, y: 2)
    }

    @ViewBuilder private var label: some View {
        if !mark.text.isEmpty {
            let anchor = mark.kind == .arrow ? tail : CGPoint(x: rect.midX, y: above ? rect.minY - 34 : rect.maxY + 34)
            let x = min(max(anchor.x, 170), bounds.width - 170)
            card.frame(maxWidth: 320).fixedSize(horizontal: false, vertical: true)
                .position(x: x, y: mark.kind == .arrow ? anchor.y + (above ? -18 : 18) : anchor.y)
                .opacity(Double(progress))
        }
    }
}

/// Words that appear letter by letter, the way they would be written. The whole text is laid out from the
/// start, so nothing shifts as it fills in.
struct Handwriting: View {
    let text: String
    let color: Color
    let animate: Bool
    @State private var began = Date()
    private var pace: Double { min(0.035, 1.6 / Double(max(text.count, 1))) }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: !animate || Date().timeIntervalSince(began) > Double(text.count) * pace + 0.3)) { t in
            let shown = animate ? min(text.count, Int(t.date.timeIntervalSince(began) / pace)) : text.count
            (Text(text.prefix(shown)).foregroundColor(color) + Text(text.dropFirst(shown)).foregroundColor(.clear))
                .font(.custom("Bradley Hand", size: 34).weight(.bold))
        }
    }
}

/// A curve through the points. Two points, or a sharp zigzag of a few, stay straight.
struct Smooth: Shape {
    let points: [CGPoint]
    func path(in _: CGRect) -> Path {
        Path { p in
            guard let first = points.first else { return }
            p.move(to: first)
            guard points.count > 4 else { p.addLines(points); return }
            for i in 0..<points.count - 1 {
                let a = points[max(i - 1, 0)], b = points[i], c = points[i + 1], d = points[min(i + 2, points.count - 1)]
                p.addCurve(to: c, control1: CGPoint(x: b.x + (c.x - a.x) / 6, y: b.y + (c.y - a.y) / 6),
                           control2: CGPoint(x: c.x - (d.x - b.x) / 6, y: c.y - (d.y - b.y) / 6))
            }
        }
    }
}

/// A circle drawn the way a hand does it, running slightly past where it began.
struct Loop: Shape {
    let rect: CGRect
    func path(in _: CGRect) -> Path {
        Path { p in
            for i in 0...64 {
                let t = Double(i) / 64, a = -2.2 + t * 6.6, grow = 1 + 0.05 * t
                let q = CGPoint(x: rect.midX + cos(a) * rect.width / 2 * grow * 1.08, y: rect.midY + sin(a) * rect.height / 2 * grow * 1.12)
                if i == 0 { p.move(to: q) } else { p.addLine(to: q) }
            }
        }
    }
}

struct Arrow: Shape {
    let tip: CGPoint, tail: CGPoint
    func path(in _: CGRect) -> Path {
        Path { p in
            let bend = CGPoint(x: (tip.x + tail.x) / 2, y: tip.y)
            p.move(to: tail)
            p.addQuadCurve(to: tip, control: bend)
            let a = atan2(tip.y - bend.y, tip.x - bend.x)
            for s in [2.6, -2.6] {
                p.move(to: tip)
                p.addLine(to: CGPoint(x: tip.x + cos(a + s) * 18, y: tip.y + sin(a + s) * 18))
            }
        }
    }
}
