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
}

struct NumberTag: Identifiable { let id: Int; let point: CGPoint }

/// Everything Tandem draws on top of the screen. Positions are in global top-left coordinates.
@MainActor
final class OverlayModel: ObservableObject {
    @Published var marks: [Mark] = []
    @Published var numbers: [NumberTag] = []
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

    init(ax: AXReader) {
        self.ax = ax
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

    func add(_ kind: MarkKind, at rect: CGRect, anchor: Int?, text: String) {
        // A note on something already circled becomes that drawing's label.
        if kind == .note, let anchor, let i = model.marks.lastIndex(where: { $0.anchor == anchor && $0.text.isEmpty }) {
            model.marks[i].text = text
            return
        }
        model.marks.append(Mark(kind: kind, rect: rect, text: text, color: pen, background: paper, anchor: anchor))
        startFollowing()
    }

    func line(_ points: [CGPoint]) {
        let xs = points.map(\.x), ys = points.map(\.y)
        let box = CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
        model.marks.append(Mark(kind: nil, rect: box, points: points, color: pen))
    }

    func color(_ name: String, _ background: String?) -> Bool {
        guard let c = Self.color(name) else { return false }
        pen = c
        paper = background.flatMap(Self.color)
        return true
    }

    func numbers(_ map: ScreenMap) {
        model.numbers = map.elements.filter { $0.role != "text" && $0.role != "image" }
            .map { NumberTag(id: $0.id, point: CGPoint(x: $0.frame.minX, y: $0.frame.minY)) }
    }

    func clear() {
        model.marks = []
        model.numbers = []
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
        follow = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.reposition() }
        }
    }

    private var repositioning = false
    private func reposition() {
        let anchored = model.marks.compactMap { m in m.anchor.flatMap { a in ax.element(a).map { (m.id, $0) } } }
        guard !anchored.isEmpty, !repositioning else { return }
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
            ForEach(model.numbers) { n in
                let p = local(n.point)
                Text("\(n.id)").font(.system(size: 11, weight: .bold, design: .rounded)).foregroundStyle(.black)
                    .padding(.horizontal, 4).padding(.vertical, 1).background(Palette.accent, in: RoundedRectangle(cornerRadius: 4))
                    .position(x: p.x + 6, y: p.y + 4)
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

    private var stroke: StrokeStyle { StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round) }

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
            case .write:
                Text(mark.text).font(.custom("Bradley Hand", size: 34).weight(.bold)).foregroundStyle(mark.color)
                    .padding(mark.background == nil ? 0 : 10)
                    .background(mark.background ?? .clear, in: RoundedRectangle(cornerRadius: 8))
                    .shadow(color: .black.opacity(mark.background == nil ? 0.6 : 0), radius: 2)
                    .frame(maxWidth: max(200, bounds.width - rect.minX - 20), alignment: .leading)
                    .offset(x: rect.minX, y: rect.minY)
            case nil: ink(Path { $0.addLines(points) })
            }
        }
        .opacity(mark.kind == .note || mark.kind == .write || mark.kind == .highlight ? Double(progress) : 1)
        .onAppear { if animate { withAnimation(.easeOut(duration: 0.35)) { progress = 1 } } else { progress = 1 } }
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
