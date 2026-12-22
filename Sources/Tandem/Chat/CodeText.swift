import SwiftUI
import TandemCore

extension Look {
    private static func ink(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? tone(dark) : tone(light) })
    }
    /// Links need more contrast than the accent has on paper.
    static let link = ink(0xA8431F, 0xEE9A7C)
    private static let comment = ink(0x67635A, 0x9C988F), number = ink(0x855600, 0xE2B96F), type = ink(0x2B5C8A, 0x92BCE3), call = ink(0x6C468C, 0xC7ABE8)
    static func code(_ k: Syntax.Kind) -> Color {
        switch k {
        case .plain: return text
        case .comment: return comment
        case .string: return added
        case .keyword: return link
        case .number: return number
        case .type: return type
        case .call: return call
        }
    }
}

/// Code in colour. Finished code is worked out once and kept.
@MainActor
enum CodeText {
    private final class Kept { let text: AttributedString; init(_ t: AttributedString) { text = t } }
    private static let kept: NSCache<NSString, Kept> = { let c = NSCache<NSString, Kept>(); c.countLimit = 1_500; return c }()

    static func styled(_ code: String, _ language: String) -> AttributedString {
        let key = (language + "\u{1}" + code) as NSString
        if let k = kept.object(forKey: key) { return k.text }
        let out = styled(Syntax.runs(code, language))
        kept.setObject(Kept(out), forKey: key)
        return out
    }

    static func styled(_ runs: [Syntax.Run]) -> AttributedString {
        var out = AttributedString()
        for r in runs {
            var a = AttributedString(r.text)
            a.foregroundColor = Look.code(r.kind)
            if r.kind == .comment { a.inlinePresentationIntent = .emphasized }
            out.append(a)
        }
        return out
    }

    /// The same colours, a few lines at a time.
    static func blocks(_ code: String, _ language: String) -> [[Syntax.Run]] { Syntax.blocks(Syntax.runs(code, language), lines: 16) }
}

/// A few lines of code that is still arriving.
struct CodeBlock: View, Equatable {
    let runs: [Syntax.Run]
    var body: some View { Text(CodeText.styled(runs)) }
}

/// The sites a reply took its facts from.
struct Sources: View {
    let links: [Web.Link]
    @Environment(\.openURL) private var open
    var body: some View {
        let all = sites
        HStack(spacing: 6) {
            Image(systemName: "globe").font(.system(size: 11)).foregroundStyle(Look.quiet).accessibilityHidden(true)
            ForEach(all.prefix(5)) { l in
                Button { if let u = URL(string: l.url) { open(u) } } label: { Text(l.host).lineLimit(1) }
                    .buttonStyle(SourcePill()).help(l.url).accessibilityLabel("Source: \(l.host)")
            }
            if all.count > 5 { Text("and \(all.count - 5) more").font(.system(size: 12)).foregroundStyle(Look.quiet) }
        }
    }
    private var sites: [Web.Link] { var seen = Set<String>(); return links.filter { seen.insert($0.host).inserted } }

    private struct SourcePill: ButtonStyle {
        @State private var over = false
        func makeBody(configuration: Configuration) -> some View {
            configuration.label.font(.system(size: 12)).foregroundStyle(Look.text).padding(.horizontal, 10).frame(height: 24)
                .background(over ? Look.said : Look.pill, in: Capsule()).contentShape(Capsule()).opacity(configuration.isPressed ? 0.6 : 1).onHover { over = $0 }
        }
    }
}

/// Comes into view once the liquid under it has spread out.
struct Surfacing: ViewModifier {
    let on: Bool
    @State private var there = false
    @Environment(\.accessibilityReduceMotion) private var still
    func body(content: Content) -> some View {
        content.opacity(!on || there || still ? 1 : 0)
            .onAppear { if on { withAnimation(.easeOut(duration: 0.24).delay(0.14)) { there = true } } }
    }
}
