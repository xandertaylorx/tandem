import AppKit
import SwiftUI
import TandemCore

/// A shell and what it shows. Bytes are worked through off the main thread, so a flood of them never holds up the window.
final class TerminalModel: ObservableObject, @unchecked Sendable {
    let folder: String
    private let lock = NSLock()
    private var screen = TerminalScreen(rows: 24, columns: 80)
    private var session: ShellSession?
    private var drawing = false
    @MainActor weak var view: TerminalView?
    @MainActor @Published private(set) var over = false
    @MainActor @Published private(set) var problem: String?

    init(folder: String) { self.folder = folder }

    var now: TerminalScreen { lock.withLock { screen } }

    @MainActor func start(rows: Int, columns: Int) {
        guard session == nil, !staged else { return resize(rows: rows, columns: columns) }
        over = false
        problem = nil
        lock.withLock { screen = TerminalScreen(rows: rows, columns: columns) }
        do {
            session = try ShellSession(folder: folder, rows: rows, columns: columns, heard: { [weak self] in self?.heard($0) }, ended: { [weak self] in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.session = nil; self?.over = true; self?.view?.needsDisplay = true } }
            })
        } catch { problem = error.localizedDescription }
    }

    @MainActor func resize(rows: Int, columns: Int) {
        let changed = lock.withLock { () -> Bool in
            guard rows != screen.rows || columns != screen.columns else { return false }
            screen.resize(rows: rows, columns: columns)
            return true
        }
        if changed { session?.resize(rows: rows, columns: columns) }
    }

    private func heard(_ data: Data) {
        let (answer, draw) = lock.withLock { () -> ([UInt8], Bool) in
            screen.feed(data)
            let r = screen.replies
            screen.replies = []
            defer { drawing = true }
            return (r, !drawing)
        }
        if !answer.isEmpty { session?.send(answer) }
        if draw {
            DispatchQueue.main.async { [self] in
                lock.withLock { drawing = false }
                MainActor.assumeIsolated { view?.needsDisplay = true }
            }
        }
    }

    @MainActor func send(_ bytes: [UInt8]) { session?.send(bytes) }
    /// Development only, for pictures.
    private var staged = false
    func preview(_ s: String) { staged = true; lock.withLock { screen.feed(Array(s.utf8)) } }
}

struct TerminalPane: View {
    @ObservedObject var terminal: TerminalModel
    let ask: (String) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TerminalSurface(terminal: terminal).padding(.leading, 14).padding(.trailing, 6)
            HStack {
                if let p = terminal.problem { Text(p).foregroundStyle(Look.problem) }
                else if terminal.over { Text("Ended. Press Return to start again.").foregroundStyle(Look.quiet) }
                else { Text(NSString(string: terminal.folder).lastPathComponent).foregroundStyle(Look.quiet).lineLimit(1).help(terminal.folder) }
                Spacer()
                Button("Ask about this") {
                    let words = terminal.view?.selectedText ?? terminal.now.text(last: 40)
                    if !words.isEmpty { ask(words) }
                }.buttonStyle(QuietButton()).help("Puts what you selected, or the last 40 lines, in your message")
            }.font(.system(size: 12)).padding(.horizontal, 14).frame(height: 38)
        }
    }
}

private struct TerminalSurface: NSViewRepresentable {
    let terminal: TerminalModel
    func makeNSView(context: Context) -> TerminalView { TerminalView(terminal) }
    func updateNSView(_ view: TerminalView, context: Context) {}
}

final class TerminalView: NSView {
    private let model: TerminalModel
    private static let plain = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
    private static let bold = NSFont.monospacedSystemFont(ofSize: 12, weight: .bold)
    private static let cell = CGSize(width: ("M" as NSString).size(withAttributes: [.font: plain]).width, height: 17)
    /// How many lines up from the end is being looked at.
    private var back = 0, wheel: CGFloat = 0
    private struct Spot: Comparable { var line: Int, column: Int; static func < (a: Spot, b: Spot) -> Bool { (a.line, a.column) < (b.line, b.column) } }
    private var from: Spot?, to: Spot?

    init(_ model: TerminalModel) {
        self.model = model
        super.init(frame: .zero)
        model.view = self
        setAccessibilityElement(true)
        setAccessibilityRole(.textArea)
        setAccessibilityLabel("Terminal")
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func accessibilityValue() -> Any? { model.now.text(last: 60) }
    override func becomeFirstResponder() -> Bool { needsDisplay = true; return true }
    override func resignFirstResponder() -> Bool { needsDisplay = true; return true }

    override func layout() {
        super.layout()
        guard bounds.width > 40, bounds.height > 30 else { return }
        model.start(rows: Int(bounds.height / Self.cell.height), columns: Int(bounds.width / Self.cell.width))
        needsDisplay = true
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        DispatchQueue.main.async { [weak self] in if let self { self.window?.makeFirstResponder(self) } }
    }
    override func viewDidChangeEffectiveAppearance() { needsDisplay = true }

    // MARK: Drawing

    private static let light: [UInt32] = [0x141413, 0xA8341F, 0x4F6B2F, 0x8A6414, 0x2F5F8F, 0x7A4A80, 0x2C6F6B, 0x6B6860, 0x87857C, 0xC4502F, 0x64863C, 0xA67A1C, 0x3E78B2, 0x9A5FA1, 0x378C87, 0x3D3D3A]
    private static let dark: [UInt32] = [0x3D3D3A, 0xF0917C, 0xA9C48A, 0xE3BE74, 0x8FB6DE, 0xCDA2D2, 0x8CCBC6, 0xD6D3C8, 0x87857C, 0xF7AB99, 0xC0D8A4, 0xF0D195, 0xABCBEC, 0xDDBBE1, 0xA9DEDA, 0xFAF9F5]
    private var night: Bool { effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }

    private func colour(_ i: TerminalScreen.Ink, _ usual: NSColor) -> NSColor {
        switch i {
        case .plain: return usual
        case .rgb(let r, let g, let b): return NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1)
        case .palette(let n) where n < 16: return Look.tone((night ? Self.dark : Self.light)[Int(n)])
        case .palette(let n) where n < 232:
            let k = Int(n) - 16, s: [CGFloat] = [0, 95, 135, 175, 215, 255]
            return NSColor(srgbRed: s[k / 36] / 255, green: s[k / 6 % 6] / 255, blue: s[k % 6] / 255, alpha: 1)
        case .palette(let n): return NSColor(white: CGFloat(8 + (Int(n) - 232) * 10) / 255, alpha: 1)
        }
    }

    override func draw(_ dirty: NSRect) {
        let s = model.now, ink = Look.tone(night ? 0xFAF9F5 : 0x141413), paper = Look.tone(night ? 0x191817 : 0xF1EFE7)
        back = min(back, s.past.count)
        let first = s.past.count - back, w = Self.cell.width, h = Self.cell.height
        let chosen = selection
        for r in 0..<s.rows {
            let n = first + r, line = n < s.past.count ? s.past[n] : s.lines[n - s.past.count], y = CGFloat(r) * h
            var c = 0
            while c < line.count {
                let style = line[c].style
                var end = c + 1, simple = line[c].text.utf8.count == 1
                // Letters of one kind are drawn together. Anything unusual gets its own place, so columns stay straight.
                while simple, end < line.count, line[end].style == style, line[end].text.utf8.count == 1 { end += 1 }
                if !simple { while end < line.count, line[end].text.isEmpty { end += 1 }; simple = false }
                var fore = colour(style.fore, ink), behind = colour(style.back, paper)
                if style.inverse { swap(&fore, &behind) }
                if style.dim { fore = fore.withAlphaComponent(0.6) }
                let x = CGFloat(c) * w
                if style.back != .plain || style.inverse { behind.setFill(); NSRect(x: x, y: y, width: CGFloat(end - c) * w + 0.3, height: h).fill() }
                let text = line[c..<end].map(\.text).joined()
                if text.contains(where: { $0 != " " }) || style.underline {
                    var a: [NSAttributedString.Key: Any] = [.font: style.bold ? Self.bold : Self.plain, .foregroundColor: fore, .ligature: 0]
                    if style.underline { a[.underlineStyle] = NSUnderlineStyle.single.rawValue }
                    if style.italic { a[.obliqueness] = 0.15 }
                    (text as NSString).draw(at: NSPoint(x: x, y: y + 1), withAttributes: a)
                }
                c = end
            }
            if let (a, b) = chosen, n >= a.line, n <= b.line {
                let left = n == a.line ? a.column : 0, right = n == b.line ? b.column : s.columns
                Look.tone(0xD97757, 0.28).setFill()
                NSRect(x: CGFloat(left) * w, y: y, width: CGFloat(max(0, right - left)) * w, height: h).fill()
            }
        }
        let at = s.past.count + s.row - first
        if s.showsCursor, at < s.rows, model.view === self {
            let box = NSRect(x: CGFloat(s.column) * w, y: CGFloat(at) * h, width: w, height: h - 1), path = NSBezierPath(roundedRect: box, xRadius: 2.5, yRadius: 2.5)
            if window?.firstResponder === self { Look.tone(0xD97757, 0.75).setFill(); path.fill() } else { Look.tone(0xD97757).setStroke(); path.stroke() }
        }
    }

    // MARK: Keys

    override func keyDown(with e: NSEvent) {
        if MainActor.assumeIsolated({ model.over }) {
            if e.keyCode == 36 { model.start(rows: Int(bounds.height / Self.cell.height), columns: Int(bounds.width / Self.cell.width)) }
            return
        }
        guard !e.modifierFlags.contains(.command) else { return super.keyDown(with: e) }
        back = 0; from = nil; to = nil
        let esc = "\u{1B}", lead = model.now.applicationKeys ? "\u{1B}O" : "\u{1B}[", option = e.modifierFlags.contains(.option)
        let out: String
        switch Int(e.keyCode) {
        case 123: out = option ? esc + "b" : lead + "D"
        case 124: out = option ? esc + "f" : lead + "C"
        case 125: out = lead + "B"
        case 126: out = lead + "A"
        case 115: out = lead + "H"
        case 119: out = lead + "F"
        case 116: out = esc + "[5~"
        case 121: out = esc + "[6~"
        case 117: out = esc + "[3~"
        case 51: out = option ? esc + "\u{7F}" : "\u{7F}"
        case 48: out = e.modifierFlags.contains(.shift) ? esc + "[Z" : "\t"
        default: out = e.characters ?? ""
        }
        if !out.unicodeScalars.contains(where: { (0xF700...0xF8FF).contains($0.value) }) { model.send(Array(out.utf8)) }
        needsDisplay = true
    }

    @objc func paste(_ sender: Any?) {
        guard let t = NSPasteboard.general.string(forType: .string) else { return }
        // Without its end mark, pasted text cannot pretend to have been typed.
        let clean = t.replacingOccurrences(of: "\r\n", with: "\r").replacingOccurrences(of: "\n", with: "\r").replacingOccurrences(of: "\u{1B}", with: "")
        model.send(Array((model.now.bracketsPaste ? "\u{1B}[200~" + clean + "\u{1B}[201~" : clean).utf8))
    }
    @objc func copy(_ sender: Any?) {
        guard let t = selectedText else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(t, forType: .string)
    }

    // MARK: Mouse

    private var selection: (Spot, Spot)? { from.flatMap { a in to.flatMap { b in a == b ? nil : (min(a, b), max(a, b)) } } }
    var selectedText: String? {
        guard let (a, b) = selection else { return nil }
        let s = model.now, all = s.past + s.lines
        return (a.line...min(b.line, all.count - 1)).filter { $0 >= 0 }.map { n -> String in
            let l = all[n], left = n == a.line ? min(a.column, l.count) : 0, right = n == b.line ? min(b.column, l.count) : l.count
            return TerminalScreen.string(Array(l[left..<max(left, right)]))
        }.joined(separator: "\n")
    }
    private func spot(_ e: NSEvent) -> Spot {
        let p = convert(e.locationInWindow, from: nil), s = model.now
        return Spot(line: s.past.count - back + min(s.rows - 1, max(0, Int(p.y / Self.cell.height))), column: min(s.columns, max(0, Int((p.x / Self.cell.width).rounded()))))
    }
    override func mouseDown(with e: NSEvent) { window?.makeFirstResponder(self); from = spot(e); to = from; needsDisplay = true }
    override func mouseDragged(with e: NSEvent) { to = spot(e); needsDisplay = true }
    override func scrollWheel(with e: NSEvent) {
        wheel += e.hasPreciseScrollingDeltas ? e.scrollingDeltaY / Self.cell.height : e.scrollingDeltaY * 3
        let n = Int(wheel)
        guard n != 0 else { return }
        wheel -= CGFloat(n)
        let s = model.now
        if s.isAlternate {
            // Editors and pagers have nothing above them. They move with the arrow keys.
            for _ in 0..<min(20, abs(n)) { model.send(Array(((s.applicationKeys ? "\u{1B}O" : "\u{1B}[") + (n > 0 ? "A" : "B")).utf8)) }
        } else { back = min(s.past.count, max(0, back + n)); needsDisplay = true }
    }
}
