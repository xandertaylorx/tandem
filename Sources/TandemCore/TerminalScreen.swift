import Foundation

/// What a terminal shows, worked out from the bytes a program writes. Understands what shells, editors and pagers use.
public struct TerminalScreen: Sendable {
    public enum Ink: Equatable, Sendable { case plain, palette(UInt8), rgb(UInt8, UInt8, UInt8) }
    public struct Style: Equatable, Sendable {
        public var fore = Ink.plain, back = Ink.plain
        public var bold = false, dim = false, italic = false, underline = false, inverse = false
    }
    public struct Cell: Equatable, Sendable {
        /// Empty for the second half of a wide character.
        public var text = " "
        public var style = Style()
    }

    public private(set) var rows: Int
    public private(set) var columns: Int
    public private(set) var lines: [[Cell]]
    /// Lines that have scrolled off the top.
    public private(set) var past: [[Cell]] = []
    public private(set) var row = 0
    public private(set) var column = 0
    public private(set) var showsCursor = true
    public private(set) var title = ""
    /// Arrow keys and pasted text are sent differently when a program asks for it.
    public private(set) var applicationKeys = false
    public private(set) var bracketsPaste = false
    /// What the program asked to be told, such as where the cursor is.
    public var replies: [UInt8] = []

    private var style = Style(), top = 0, bottom: Int
    private var kept: (row: Int, column: Int, style: Style) = (0, 0, Style())
    private var other: (lines: [[Cell]], row: Int, column: Int)?
    private var wraps = true, wrapNext = false, inserts = false, drawsLines = false
    private enum Reading { case text, escape, control, string, stringEnd, charset }
    private var reading = Reading.text, sequence: [UInt8] = [], waiting: [UInt8] = []
    static let keeps = 4_000

    public init(rows: Int = 24, columns: Int = 80) {
        self.rows = max(2, rows); self.columns = max(2, columns)
        bottom = self.rows - 1
        lines = Array(repeating: Array(repeating: Cell(), count: self.columns), count: self.rows)
    }

    public var isAlternate: Bool { other != nil }

    /// The last lines as plain text, without the empty ones at the end.
    public func text(last n: Int) -> String {
        var all = (past.suffix(n) + lines).map(Self.string)
        while all.last?.isEmpty == true { all.removeLast() }
        return all.suffix(n).joined(separator: "\n")
    }
    public static func string(_ line: [Cell]) -> String {
        var s = line.map(\.text).joined()
        while s.last == " " { s.removeLast() }
        return s
    }

    public mutating func resize(rows r: Int, columns c: Int) {
        let r = max(2, r), c = max(2, c)
        guard r != rows || c != columns else { return }
        func fit(_ all: [[Cell]]) -> [[Cell]] { all.map { $0.count >= c ? Array($0.prefix(c)) : $0 + Array(repeating: Cell(), count: c - $0.count) } }
        lines = fit(lines)
        if r < lines.count {
            // Empty lines below the cursor go first, then lines move off the top.
            let spare = min(lines.count - r, lines.count - 1 - row), up = lines.count - r - spare
            lines.removeLast(spare)
            if up > 0 { if other == nil { past += lines.prefix(up) }; lines.removeFirst(up); row -= up }
        } else {
            let back = other == nil ? min(r - lines.count, past.count) : 0
            if back > 0 { lines = fit(Array(past.suffix(back))) + lines; past.removeLast(back); row += back }
            while lines.count < r { lines.append(Array(repeating: Cell(), count: c)) }
        }
        if let o = other {
            var l = fit(o.lines)
            while l.count < r { l.append(Array(repeating: Cell(), count: c)) }
            other = (Array(l.suffix(r)), min(o.row, r - 1), min(o.column, c - 1))
        }
        rows = r; columns = c; top = 0; bottom = r - 1
        row = min(max(0, row), r - 1); column = min(column, c - 1); wrapNext = false
    }

    public mutating func feed(_ bytes: some Sequence<UInt8>) { for b in bytes { take(b) } }

    private mutating func take(_ b: UInt8) {
        switch reading {
        case .string:
            if b == 7 { finishString() } else if b == 0x1B { reading = .stringEnd } else if sequence.count < 4_096 { sequence.append(b) }
            return
        case .stringEnd:
            finishString()
            if b != 0x5C { reading = .escape; take(b) }
            return
        case .charset: drawsLines = b == 0x30; reading = .text; return
        case .escape: escape(b); return
        case .control:
            if b == 0x1B { reading = .escape; sequence = [] }
            else if b < 0x20 { plainControl(b) }
            else if (0x40...0x7E).contains(b) { reading = .text; control(b) }
            else if sequence.count < 256 { sequence.append(b) }
            return
        case .text: break
        }
        if b == 0x1B { waiting = []; reading = .escape; return }
        if b < 0x20 || b == 0x7F { waiting = []; plainControl(b); return }
        if b < 0x80 { waiting = []; put(drawsLines ? Self.line(b) : String(UnicodeScalar(b))); return }
        // The rest of a longer character may come in the next piece.
        if b & 0xC0 == 0xC0 { waiting = [b] } else if !waiting.isEmpty { waiting.append(b) } else { return }
        let need = waiting[0] >= 0xF0 ? 4 : waiting[0] >= 0xE0 ? 3 : 2
        if waiting.count == need { let s = String(decoding: waiting, as: UTF8.self); waiting = []; put(s) }
    }

    private static func line(_ b: UInt8) -> String {
        let map: [UInt8: String] = [0x6A: "┘", 0x6B: "┐", 0x6C: "┌", 0x6D: "└", 0x6E: "┼", 0x71: "─", 0x74: "├", 0x75: "┤", 0x76: "┴", 0x77: "┬", 0x78: "│", 0x61: "▒"]
        return map[b] ?? String(UnicodeScalar(b))
    }

    static func width(_ s: String) -> Int {
        guard let u = s.unicodeScalars.first else { return 0 }
        let v = u.value
        if v == 0x200D || (0xFE00...0xFE0F).contains(v) || (0x1F3FB...0x1F3FF).contains(v) { return 0 }
        if [.nonspacingMark, .enclosingMark].contains(u.properties.generalCategory) { return 0 }
        let wide = (0x1100...0x115F).contains(v) || (0x2E80...0xA4CF).contains(v) || (0xAC00...0xD7A3).contains(v) || (0xF900...0xFAFF).contains(v)
            || (0xFE30...0xFE6F).contains(v) || (0xFF00...0xFF60).contains(v) || (0x1F300...0x1FAFF).contains(v) || (0x20000...0x3FFFD).contains(v)
        return wide || u.properties.isEmojiPresentation ? 2 : 1
    }

    private mutating func put(_ s: String) {
        let w = Self.width(s)
        if w == 0 {
            // An accent or joiner belongs to the character before it.
            var c = wrapNext ? column : column - 1
            if c > 0, lines[row][c].text.isEmpty { c -= 1 }
            if c >= 0, lines[row][c].text.unicodeScalars.count < 12 { lines[row][c].text += s }
            return
        }
        if wrapNext || column + w > columns {
            if wraps { column = 0; down() } else { column = columns - w }
            wrapNext = false
        }
        if inserts { lines[row].insert(contentsOf: Array(repeating: Cell(), count: w), at: column); lines[row].removeLast(w) }
        // Writing over half of a wide character removes the other half.
        if lines[row][column].text.isEmpty, column > 0 { lines[row][column - 1].text = " " }
        if column + w < columns, lines[row][column + w].text.isEmpty { lines[row][column + w].text = " " }
        lines[row][column] = Cell(text: s, style: style)
        if w == 2 { lines[row][column + 1] = Cell(text: "", style: style) }
        if column + w >= columns { column = columns - 1; wrapNext = true } else { column += w }
    }

    private var blank: Cell { Cell(text: " ", style: Style(back: style.back)) }

    private mutating func plainControl(_ b: UInt8) {
        switch b {
        case 8: column = max(0, column - 1); wrapNext = false
        case 9: column = min(columns - 1, (column / 8 + 1) * 8); wrapNext = false
        case 10, 11, 12: down()
        case 13: column = 0; wrapNext = false
        case 14: drawsLines = true
        case 15: drawsLines = false
        default: break
        }
    }

    private mutating func down() {
        wrapNext = false
        if row == bottom { scroll(1) } else if row < rows - 1 { row += 1 }
    }

    private mutating func scroll(_ n: Int) {
        for _ in 0..<min(abs(n), bottom - top + 1) {
            let empty = Array(repeating: blank, count: columns)
            if n > 0 {
                let gone = lines.remove(at: top)
                if top == 0, other == nil { past.append(gone); if past.count > Self.keeps + 500 { past.removeFirst(500) } }
                lines.insert(empty, at: bottom)
            } else { lines.remove(at: bottom); lines.insert(empty, at: top) }
        }
    }

    private mutating func escape(_ b: UInt8) {
        reading = .text
        switch b {
        case 0x5B: reading = .control; sequence = []
        case 0x5D, 0x50, 0x58, 0x5E, 0x5F: reading = .string; sequence = [b]
        case 0x28, 0x29, 0x2A, 0x2B: reading = .charset
        case 0x37: kept = (row, column, style)
        case 0x38: (row, column, style) = (min(kept.row, rows - 1), min(kept.column, columns - 1), kept.style); wrapNext = false
        case 0x44: down()
        case 0x45: column = 0; down()
        case 0x4D: if row == top { scroll(-1) } else if row > 0 { row -= 1 }
        case 0x63: let keep = past; self = TerminalScreen(rows: rows, columns: columns); past = keep
        default: break
        }
    }

    private mutating func finishString() {
        reading = .text
        let s = String(decoding: sequence.dropFirst(), as: UTF8.self)
        if sequence.first == 0x5D, s.hasPrefix("0;") || s.hasPrefix("2;") { title = String(s.dropFirst(2).prefix(200)) }
        sequence = []
    }

    private mutating func control(_ final: UInt8) {
        let asked = sequence.first == 0x3F, odd = sequence.contains { (0x3C...0x3E).contains($0) || (0x20...0x2F).contains($0) }
        let text = String(decoding: sequence.filter { ($0 >= 0x30 && $0 <= 0x3B) }, as: UTF8.self).replacingOccurrences(of: ":", with: ";")
        let p = text.split(separator: ";", omittingEmptySubsequences: false).map { min(Int($0) ?? 0, 9_999) }
        func n(_ i: Int, _ usual: Int = 1) -> Int { p.indices.contains(i) && p[i] > 0 ? p[i] : usual }
        if odd { return }
        if !asked || final != 0x6D { wrapNext = final == 0x6D ? wrapNext : false }
        switch final {
        case 0x41: row = max(row >= top ? top : 0, row - n(0))
        case 0x42, 0x65: row = min(row <= bottom ? bottom : rows - 1, row + n(0))
        case 0x43, 0x61: column = min(columns - 1, column + n(0))
        case 0x44: column = max(0, column - n(0))
        case 0x45: column = 0; row = min(rows - 1, row + n(0))
        case 0x46: column = 0; row = max(0, row - n(0))
        case 0x47, 0x60: column = min(columns, n(0)) - 1
        case 0x48, 0x66: row = min(rows, n(0)) - 1; column = min(columns, n(1)) - 1
        case 0x64: row = min(rows, n(0)) - 1
        case 0x4A:
            let how = n(0, 0)
            if how == 3 { past = []; return }
            if how == 0 { wipe(row, column..<columns); for r in row + 1..<max(row + 1, rows) { wipe(r, 0..<columns) } }
            if how == 1 { wipe(row, 0..<column + 1); for r in 0..<row { wipe(r, 0..<columns) } }
            if how == 2 { for r in 0..<rows { wipe(r, 0..<columns) } }
        case 0x4B: let how = n(0, 0); wipe(row, how == 0 ? column..<columns : how == 1 ? 0..<column + 1 : 0..<columns)
        case 0x4C, 0x4D:
            guard row >= top, row <= bottom else { return }
            for _ in 0..<min(n(0), bottom - row + 1) {
                if final == 0x4C { lines.remove(at: bottom); lines.insert(Array(repeating: blank, count: columns), at: row) }
                else { lines.remove(at: row); lines.insert(Array(repeating: blank, count: columns), at: bottom) }
            }
        case 0x40: let k = min(n(0), columns - column); lines[row].insert(contentsOf: Array(repeating: blank, count: k), at: column); lines[row].removeLast(k)
        case 0x50: let k = min(n(0), columns - column); lines[row].removeSubrange(column..<column + k); lines[row] += Array(repeating: blank, count: k)
        case 0x58: wipe(row, column..<min(columns, column + n(0)))
        case 0x53: scroll(n(0))
        case 0x54: scroll(-n(0))
        case 0x72 where !asked:
            let a = n(0) - 1, b = min(rows, n(1, rows)) - 1
            if a < b { top = a; bottom = b; row = 0; column = 0 }
        case 0x73: kept = (row, column, style)
        case 0x75: row = min(kept.row, rows - 1); column = min(kept.column, columns - 1)
        case 0x6D where !asked: colour(p)
        case 0x6E: if n(0) == 6 { replies += Array("\u{1B}[\(row + 1);\(column + 1)R".utf8) } else if n(0) == 5 { replies += Array("\u{1B}[0n".utf8) }
        case 0x63: replies += Array("\u{1B}[?6c".utf8)
        case 0x68, 0x6C:
            let on = final == 0x68
            for m in p {
                if !asked { if m == 4 { inserts = on }; continue }
                switch m {
                case 1: applicationKeys = on
                case 7: wraps = on
                case 25: showsCursor = on
                case 2004: bracketsPaste = on
                case 47, 1047, 1049: alternate(on)
                default: break
                }
            }
        default: break
        }
    }

    private mutating func alternate(_ on: Bool) {
        if on, other == nil {
            other = (lines, row, column)
            lines = Array(repeating: Array(repeating: Cell(), count: columns), count: rows)
        } else if !on, let o = other { lines = o.lines; row = o.row; column = o.column; other = nil }
        top = 0; bottom = rows - 1
    }

    private mutating func wipe(_ r: Int, _ range: Range<Int>) { for c in range where c < columns { lines[r][c] = blank } }

    private mutating func colour(_ p: [Int]) {
        var i = 0
        func more() -> (Ink, Int)? {
            if p.count > i + 2, p[i + 1] == 5 { return (.palette(UInt8(clamping: p[i + 2])), 2) }
            if p.count > i + 4, p[i + 1] == 2 { return (.rgb(UInt8(clamping: p[i + 2]), UInt8(clamping: p[i + 3]), UInt8(clamping: p[i + 4])), 4) }
            return nil
        }
        if p.isEmpty { style = Style() }
        while i < p.count {
            switch p[i] {
            case 0: style = Style()
            case 1: style.bold = true
            case 2: style.dim = true
            case 3: style.italic = true
            case 4: style.underline = true
            case 7: style.inverse = true
            case 22: style.bold = false; style.dim = false
            case 23: style.italic = false
            case 24: style.underline = false
            case 27: style.inverse = false
            case 30...37: style.fore = .palette(UInt8(p[i] - 30))
            case 38: if let (c, n) = more() { style.fore = c; i += n } else { return }
            case 39: style.fore = .plain
            case 40...47: style.back = .palette(UInt8(p[i] - 40))
            case 48: if let (c, n) = more() { style.back = c; i += n } else { return }
            case 49: style.back = .plain
            case 90...97: style.fore = .palette(UInt8(p[i] - 82))
            case 100...107: style.back = .palette(UInt8(p[i] - 92))
            default: break
            }
            i += 1
        }
    }
}

/// The user's own shell, running in a terminal.
public final class ShellSession: @unchecked Sendable {
    private let main: Int32
    private let pid: pid_t
    private let source: DispatchSourceRead
    private let queue = DispatchQueue(label: "tandem.terminal")
    /// Asked for before the shell had started. Only touched on the queue.
    private final class Size { var wanted: winsize?; var started = false }
    private let size: Size

    /// `heard` and `ended` are called on a queue of the session's own.
    public init(folder: String, rows: Int, columns: Int, heard: @escaping @Sendable (Data) -> Void, ended: @escaping @Sendable () -> Void) throws {
        let fd = posix_openpt(O_RDWR | O_NOCTTY)
        guard fd >= 0, grantpt(fd) == 0, unlockpt(fd) == 0, let name = ptsname(fd) else { if fd >= 0 { close(fd) }; throw ProviderError("A terminal could not be opened.") }
        var first = winsize(ws_row: UInt16(rows), ws_col: UInt16(columns), ws_xpixel: 0, ws_ypixel: 0)
        _ = ioctl(fd, TIOCSWINSZ, &first)
        var env = Spawn.environment()
        env["TERM"] = "xterm-256color"; env["COLORTERM"] = "truecolor"; env["TERM_PROGRAM"] = "Tandem"
        if env["LANG"] == nil { env["LANG"] = "en_US.UTF-8" }
        let shell = env["SHELL"] ?? "/bin/zsh"
        // A terminal belongs to whichever new session opens it first, so it is opened again from inside. Without that, Control-C does nothing.
        // The size is set from inside too: one given before anything has the terminal open is forgotten, and a shell that
        // takes itself to be 80 wide leaves stray marks behind in a narrower window.
        let open = "exec 0<>\"$1\" 1>&0 2>&0; /bin/stty rows \"$4\" columns \"$5\"; exec -a \"$2\" \"$3\""
        let arguments = ["sh", "-c", open, "sh", String(cString: name), "-" + NSString(string: shell).lastPathComponent, shell, String(rows), String(columns)]
        do { pid = try Spawn.start("/bin/sh", arguments, env, in: folder, terminal: String(cString: name)) } catch { close(fd); throw error }
        main = fd
        let child = pid, size = Size()
        self.size = size
        source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [source] in
            var buffer = [UInt8](repeating: 0, count: 65_536)
            let n = read(fd, &buffer, buffer.count)
            if n > 0 {
                if !size.started { size.started = true; if var w = size.wanted { _ = ioctl(fd, TIOCSWINSZ, &w) } }
                heard(Data(buffer[..<n]))
            } else if n == 0 || (errno != EAGAIN && errno != EINTR) { source.cancel() }
        }
        source.setCancelHandler {
            close(fd)
            DispatchQueue.global().async { var s: Int32 = 0; waitpid(child, &s, 0) }
            ended()
        }
        source.resume()
    }

    public func send(_ bytes: [UInt8]) {
        queue.async { [main, source] in
            var rest = bytes[...]
            while !rest.isEmpty, !source.isCancelled {
                let n = rest.withUnsafeBytes { write(main, $0.baseAddress, $0.count) }
                if n <= 0 { if errno == EINTR { continue }; return }
                rest = rest.dropFirst(n)
            }
        }
    }

    public func resize(rows: Int, columns: Int) {
        queue.async { [main, source, size] in
            guard !source.isCancelled else { return }
            var now = winsize(ws_row: UInt16(clamping: rows), ws_col: UInt16(clamping: columns), ws_xpixel: 0, ws_ypixel: 0)
            if !size.started { size.wanted = now }
            _ = ioctl(main, TIOCSWINSZ, &now)
        }
    }

    public func stop() { kill(pid, SIGHUP); queue.async { [source] in if !source.isCancelled { source.cancel() } } }
}
