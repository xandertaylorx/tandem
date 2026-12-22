import SwiftUI
import TandemCore

/// What has been heard so far, letter by letter. A letter that has not changed keeps its place and its age.
struct Spoken: Equatable {
    struct Letter: Equatable { let text: String; var x: CGFloat; var line: Int; let born: Date }
    private(set) var letters: [Letter] = []
    private(set) var words = ""
    private(set) var width: CGFloat = 0
    private(set) var lines = 1
    /// The drop that is listening. The words stand to its right, or to its left at the right edge of the screen.
    var beside = CGRect.zero
    var leftwards = false
    var scale: CGFloat = 1
    var tone = Tone(light: true, bare: false)
    /// When the request was taken.
    var gone: Date?

    static let widest: CGFloat = 330, most = 3
    var size: CGFloat { 20 * scale }
    var row: CGFloat { 27 * scale }
    var shown: Int { min(Self.most, lines) }
    var rect: CGRect {
        let w = width + 28 * scale, h = CGFloat(shown) * row + 14 * scale
        return CGRect(x: leftwards ? beside.minX - 12 - w : beside.maxX + 12, y: beside.midY - row / 2 - 7 * scale, width: w, height: h)
    }

    static func font(_ size: CGFloat) -> NSFont {
        let plain = Words.serif(size)
        return NSFont(descriptor: plain.fontDescriptor.withSymbolicTraits(plain.fontDescriptor.symbolicTraits.union(.italic)), size: size) ?? plain
    }

    /// Words can change as more is heard. Only what is new comes in.
    mutating func hear(_ next: String, now: Date = Date()) {
        guard next != words else { return }
        words = next
        let s = NSAttributedString(string: next, attributes: [.font: Self.font(size)]), setter = CTTypesetterCreateWithAttributedString(s)
        var out: [Letter] = [], at = 0, line = 0, longest: CGFloat = 0, same = true
        var fresh: [Int] = []
        while at < s.length {
            let n = max(1, CTTypesetterSuggestLineBreak(setter, at, Double(Self.widest * scale))), part = (next as NSString).substring(with: NSRange(location: at, length: n))
            let row = CTTypesetterCreateLine(setter, CFRange(location: at, length: n))
            var i = at
            for c in part {
                let x = CTLineGetOffsetForStringIndex(row, i, nil), text = String(c)
                same = same && out.count < letters.count && letters[out.count].text == text
                if !same { fresh.append(out.count) }
                out.append(Letter(text: text, x: x, line: line, born: same ? letters[out.count].born : now))
                i += text.utf16.count
                if c != " " { longest = max(longest, CTLineGetOffsetForStringIndex(row, i, nil)) }
            }
            at += n
            line += 1
        }
        // One after another, but a long phrase that arrives at once does not trail behind.
        let gap = min(0.035, 0.5 / Double(max(1, fresh.count)))
        for (k, i) in fresh.enumerated() { let l = out[i]; out[i] = Letter(text: l.text, x: l.x, line: l.line, born: now.addingTimeInterval(gap * Double(k))) }
        letters = out
        lines = max(1, line)
        width = longest
    }
}

struct SpokenView: View {
    let spoken: Spoken
    let level: () -> Float
    let animate: Bool
    @State private var meter = VoiceBlob.Meter()
    @Environment(\.moment) private var moment
    static let lift = 0.4

    var body: some View {
        let r = spoken.rect, k = spoken.scale, font = Font(Spoken.font(spoken.size)), first = max(0, spoken.lines - Spoken.most), room: CGFloat = 24
        TimelineView(.animation(paused: !animate || moment != nil)) { line in
            let now = moment.map { Date(timeIntervalSinceReferenceDate: $0) } ?? line.date, time = now.timeIntervalSinceReferenceDate
            let left = spoken.gone.map { now.timeIntervalSince($0) } ?? -1, fade = 1 - Wet.ramp(left, 0.05, Self.lift)
            let talk = !animate ? 0 : moment != nil ? min(1, Double(level()) * 1.6) : meter.step(left < 0 ? level() : 0, time)
            ZStack(alignment: .topLeading) {
                if !spoken.tone.bare {
                    RoundedRectangle(cornerRadius: 17 * k, style: .continuous).fill(Color(spoken.tone.plate))
                        .shadow(color: .black.opacity(0.17), radius: 12, y: 4).frame(width: r.width, height: r.height).opacity(fade)
                        .animation(animate ? .spring(duration: 0.3, bounce: 0.2) : nil, value: r.size)
                }
                Canvas { g, _ in
                    let ink = Color(spoken.tone.words)
                    for l in spoken.letters where l.line >= first && l.text != " " {
                        let age = animate ? now.timeIntervalSince(l.born) : 9
                        guard age > 0 else { continue }
                        // Rises into place, flat at first, then rides the wave.
                        let up = Wet.out(age / 0.45), wave = 0.14 * spoken.size * talk * up * sin(l.x * 0.045 / k - time * 7)
                        let away = animate && left > 0 ? -34 * k * pow(Wet.ramp(left, 0, Self.lift), 2) : 0
                        let y = room + 7 * k + (CGFloat(l.line - first) + 0.78) * spoken.row + CGFloat(1 - up) * spoken.size * 0.55 + wave + away
                        var c = g
                        c.opacity = min(1, up * 1.3) * fade
                        c.translateBy(x: room + 14 * k + l.x, y: y)
                        c.scaleBy(x: 1, y: 0.35 + 0.65 * up)
                        c.draw(Text(l.text).font(font).foregroundColor(ink), at: .zero, anchor: UnitPoint(x: 0, y: 0.78))
                    }
                }
                .frame(width: r.width + room * 2, height: r.height + room * 2).offset(x: -room, y: -room)
            }
        }
        .frame(width: r.width, height: r.height, alignment: .topLeading)
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}
