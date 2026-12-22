import AppKit
import Carbon.HIToolbox
import AVFoundation
import SwiftUI
import TandemCore

/// Command-line helpers for development:
///   --observe            print the screen map and how long it took to read
///   --ask "request"      run one request and print what happened; add --trace to see the model's side
///                        --stay <secs> to leave drawings up, --in <app> to bring an app forward first,
///                        or --panel to show the window. Approvals are always declined.
///                        --journal <folder> writes the conversation down there
///   --listen [secs] [wav] print what the microphone hears, and optionally save what the recognizer was given
///   --echo <file>       play a file with echo cancelling off, then on, and print only how loud the microphone was
///   --talk-key          check that a talk key is claimed, and that pressing and letting go are both noticed
///   --menu              print the options menu and check that choosing from it works
///   --rehearse <wav>...  play 16 kHz mono recordings through the voice code and print what would be sent
///   --draw-demo [secs]   draw one of everything
///   --draw-file <commands> <png> [backdrop] [seconds] [dark]  draw commands from a file into a picture, without touching the screen;
///                        a reply is caught that many seconds into being typed
///   --ui-shots <folder> [--panel-only]  save pictures of the panel in each state, and of Settings, in light and dark
@MainActor
enum DevTools {
    /// Pictures side by side.
    static func sheet(_ shots: [CGImage], across n: Int? = nil) -> CGImage? {
        guard shots.count > 1, let f = shots.first else { return shots.first }
        let across = n ?? min(shots.count, f.width > f.height * 2 ? 2 : 4), rows = (shots.count + across - 1) / across, w = f.width, h = f.height
        let c = CGContext(data: nil, width: w * across, height: h * rows, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        for (i, s) in shots.enumerated() { c?.draw(s, in: CGRect(x: i % across * w, y: (rows - 1 - i / across) * h, width: w, height: h)) }
        return c?.makeImage()
    }

    static func run(_ args: [String], _ app: AppDelegate) -> Bool {
        guard let mode = args.first else { return false }
        func value(_ i: Int) -> String? { args.indices.contains(i) ? args[i] : nil }
        switch mode {
        case "--observe":
            Task {
                TextReader.warm()
                let o = Observer()
                print("accessibility \(AXReader.allowed)  screen recording \(ScreenStream.allowed)")
                await o.warm()
                for i in 1...3 {
                    let t = CFAbsoluteTimeGetCurrent()
                    let r = await o.observe()
                    let ms = Int((CFAbsoluteTimeGetCurrent() - t) * 1000)
                    if i == 3 { print(r.map.describe()) }
                    print("read \(i): \(ms) ms, \(r.map.elements.count) elements, text recognition \(r.usedRecognition)")
                }
                let t = CFAbsoluteTimeGetCurrent()
                let jpeg = o.stream.jpeg(size: Observer.modelSize(CGDisplayBounds(o.stream.displayID)))
                print("picture: \(Int((CFAbsoluteTimeGetCurrent() - t) * 1000)) ms, \((jpeg?.count ?? 0) / 1024) KB")
                exit(0)
            }
        case "--ask":
            guard let text = value(1) else { return false }
            Task {
                let a = app.agent
                if let i = args.firstIndex(of: "--journal"), let path = value(i + 1) { a.journal = Journal(folder: URL(fileURLWithPath: path)) }
                if args.contains("--trace") { a.trace = { print($0, terminator: ""); fflush(stdout) } }
                a.warm()
                try? await Task.sleep(for: .seconds(1.5))
                if args.contains("--panel") { app.panel.show(); try? await Task.sleep(for: .milliseconds(300)) }
                if let i = args.firstIndex(of: "--in"), let name = value(i + 1) { _ = await a.actuator.open(app: name) }
                print("front app: \(a.observer.target?.localizedName ?? "none")")
                a.submit(text)
                var shown = 0, phase = Agent.Phase.idle
                let t0 = CFAbsoluteTimeGetCurrent()
                while a.running {
                    if a.phase != phase { phase = a.phase; print("  [\(Int((CFAbsoluteTimeGetCurrent() - t0) * 1000)) ms] \(phase)") }
                    for e in a.log.dropFirst(shown) { print("•", e.text) }
                    shown = a.log.count
                    if let q = a.approval { print("APPROVAL NEEDED:", q); try? await Task.sleep(for: .seconds(args.contains("--panel") ? 4 : 0)); a.decide(false) }
                    try? await Task.sleep(for: .milliseconds(50))
                }
                for e in a.log.dropFirst(shown) { print("•", e.text) }
                print(a.isError ? "ERROR:" : "REPLY:", a.message)
                try? await Task.sleep(for: .milliseconds(200))
                if let b = a.overlay.model.bubble { print("BUBBLE: \(b.lines) at \(b.rect)") }
                if let t = a.timing { print("screen \(t.screen) ms, first word \(t.firstWord) ms, first action \(t.firstAction) ms, total \(t.total) ms") }
                if let i = args.firstIndex(of: "--stay"), let s = value(i + 1).flatMap(Double.init) { try? await Task.sleep(for: .seconds(s)) }
                exit(a.isError ? 1 : 0)
            }
        case "--draw-file":
            // Draws the commands in a file onto a plain page and saves a picture. Nothing appears on the screen.
            guard let source = value(1), let target = value(2), let text = try? String(contentsOfFile: source, encoding: .utf8) else { return false }
            let ax = AXReader(), o = Overlay(ax: ax, stream: ScreenStream(), hidden: true)
            let b = CGDisplayBounds(CGMainDisplayID()), size = Observer.modelSize(b)
            let map = ScreenMap(app: "", window: "", display: b, size: size, elements: [])
            func box(_ t: Target) -> CGRect {
                switch t {
                case .point(let p): return CGRect(origin: o.place(p, map), size: .zero)
                case .rect(let r): return o.place(r, map)
                case .element: return .zero
                }
            }
            let backdrop = value(3).flatMap { NSImage(contentsOfFile: $0) }, dark = args.last == "dark"
            NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            func page(_ moment: Double?) -> some View {
                ZStack(alignment: .topLeading) {
                    if let backdrop { Image(nsImage: backdrop).resizable().frame(width: b.width, height: b.height) } else {
                        LinearGradient(colors: [.white, Color(white: 0.86), Color(white: 0.3)], startPoint: .leading, endPoint: .trailing)
                        VStack(alignment: .leading, spacing: 9) {
                            ForEach(0..<40, id: \.self) { _ in
                                Text(String(repeating: "Ordinary words on an ordinary page, to draw over. ", count: 6)).font(.system(size: 15)).foregroundStyle(.gray).lineLimit(1)
                            }
                        }.padding(20)
                    }
                    OverlayView(model: o.model, origin: b.origin, size: b.size, remove: { _ in }, still: true, moment: moment)
                }.frame(width: b.width, height: b.height).clipped().environment(\.colorScheme, dark ? .dark : .light)
            }
            /// The same quarter-size grey picture the live feed gives, which never includes Tandem's own drawings.
            func clutter() -> Clutter? {
                let kept = (o.model.marks, o.model.pins, o.model.board, o.model.sketches), quiet = o.sheets
                (o.model.marks, o.model.pins, o.model.board, o.model.sketches) = ([], [:], nil, [])
                defer { (o.model.marks, o.model.pins, o.model.board, o.model.sketches) = kept }
                guard let shot = ImageRenderer(content: page(nil)).cgImage else { return nil }
                let w = Int(b.width / 4), h = Int(b.height / 4)
                var pixels = [UInt8](repeating: 0, count: w * h)
                CGContext(data: &pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)?
                    .draw(shot, in: CGRect(x: 0, y: 0, width: w, height: h))
                return Clutter(GrayFrame(width: w, height: h, pixels: pixels), display: b, quiet: quiet)
            }
            var parser = CommandStream(), skipped = 0, reply = ""
            for c in parser.feed(text + "\n") {
                switch c {
                case .line(let p), .area(let p): o.resume(p)
                case .mark(let k, .rect(let r), _) where !k.points: o.resume([r.origin, CGPoint(x: r.maxX, y: r.maxY)])
                default: break
                }
                switch c {
                case .mark(let k, let t, let s):
                    var r = box(t)
                    if case .element = t { skipped += 1; continue }
                    if case .point = t, k.points { r = r.insetBy(dx: -22, dy: -22) }
                    o.add(k, at: r, anchor: nil, text: s)
                case .line(let p): o.line(p.map { o.place($0, map) })
                case .area(let p): o.line(p.map { o.place($0, map) }, filled: true)
                case .connect(let x, let y, let s): o.connect(box(x), box(y), s)
                case .board(let s):
                    o.board(s, in: b, on: b, clutter())
                case .flow(let n, let kind):
                    if o.model.board == nil { o.board("", in: b, on: b, clutter()) }
                    o.flow(n, kind)
                case .chart(let data, let bars): if o.model.board == nil { o.board("", in: b, on: b, clutter()) }; o.chart(data, bars: bars)
                case .figure(let f): if o.model.board == nil { o.board("", in: b, on: b, clutter()) }; o.figure(f)
                case .cells(let rows): if o.model.board == nil { o.board("", in: b, on: b, clutter()) }; o.cells(rows)
                // Stands for the end of a request in a file of several.
                case .look: o.endSketch(); o.settle()
                case .link(let x, let y, let s): o.link(x, y, s)
                case .sketch(let s): o.sketch(s, in: b, on: b, clutter())
                case .card(let p, let l): o.card(p, l, in: b)
                case .pin(let n, let p, let s): o.pin(n, p, s, in: b)
                case .color(let x, let y): o.color(x, y)
                case .pen(let w): o.width = w
                case .big(let s): o.big(s, in: b)
                case .clear: o.clear()
                case .say(let s), .done(let s): reply = s
                default: skipped += 1; print("not drawn: \(c)")
                }
            }
            o.endSketch()
            o.suit(all: clutter())
            if !reply.isEmpty {
                let picture = clutter()
                var bubble = Bubble(reply, scale: Bubble.scale(b))
                bubble.origin = o.spot(for: bubble.size, on: b, picture)
                bubble.dark = o.suits(dark: bubble.rect, picture)
                o.model.bubble = bubble
            }
            // Several moments, separated by commas, become a strip cropped to what was drawn.
            let moments = (value(4) ?? "").split(separator: ",").compactMap { Double($0) }
            var shots: [CGImage] = []
            for m in moments.isEmpty ? [nil] : moments.map(Optional.some) {
                let sharp = ImageRenderer(content: page(m).environment(\.moment, m))
                sharp.scale = 2
                if let i = sharp.cgImage { shots.append(i) }
            }
            if shots.count > 1 {
                let all = o.model.marks.map { m in m.label.map { m.reach.union($0.offsetBy(dx: m.rect.minX, dy: m.rect.minY)) } ?? m.reach } + (o.model.board.map { [$0.area] } ?? [])
                    + (o.model.bubble.map { [$0.rect] } ?? []) + o.extent
                let crop = all.reduce(CGRect.null) { $0.union($1) }.insetBy(dx: -50, dy: -50).intersection(b).offsetBy(dx: -b.minX, dy: -b.minY)
                shots = shots.compactMap { $0.cropping(to: CGRect(x: crop.minX * 2, y: crop.minY * 2, width: crop.width * 2, height: crop.height * 2)) }
            }
            guard let image = Self.sheet(shots),
                  let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return false }
            try? png.write(to: URL(fileURLWithPath: target))
            print("drew \(o.model.marks.count) marks, \(o.model.pins.count) cards, skipped \(skipped)")
            exit(0)
        case "--step-test":
            // Shows steps in memory and checks how they are counted.
            let o = Overlay(ax: AXReader(), stream: ScreenStream(), hidden: true)
            o.teaching = true
            func show(_ x: CGFloat) { o.add(.circle, at: CGRect(x: x, y: 300, width: 80, height: 24), anchor: nil, text: "Here") }
            func counted() -> String { o.model.steps.map { "\($0.number)\($0.passed == nil ? "" : " done")\($0.from == nil ? "" : " joined")" }.joined(separator: ", ") }
            show(200); print("first:", counted())
            o.clear(); show(205); print("same again:", counted())
            o.clear(); show(600); print("second:", counted())
            o.clear(); show(1000); print("third:", counted())
            o.endSteps(); print("ended:", counted())
            RunLoop.main.run(until: Date().addingTimeInterval(1)); print("a second later:", o.model.steps.count)
            exit(0)
        case "--smooth-test":
            Task { @MainActor in await SmoothTest().run(only: value(1)); exit(0) }
            NSApplication.shared.setActivationPolicy(.accessory)
            NSApplication.shared.run()
            return true
        case "--close-test":
            // Presses every close button, in memory, and checks that nothing is left behind.
            let o = Overlay(ax: AXReader(), stream: ScreenStream(), hidden: true), b = CGDisplayBounds(CGMainDisplayID()), m = o.model
            func left() -> String { "\(m.marks.count) marks, \(m.pins.count) cards, \(m.sketches.count) sketches, diagram \(m.board != nil)" }
            o.board("Test", in: b, on: b, nil); o.flow(["One", "Two", "Three"], .tree); o.card(.right, ["Notes", "A point"], in: b); o.endSketch()
            print("diagram:", left(), "| X inside the card and on screen:", m.board.map { $0.area.contains(Overlay.corner($0.area)) && b.contains($0.area) } ?? false)
            if let id = m.board?.id { o.remove(id) }
            print("after X:", left())
            o.sketch("Test", in: b, on: b, nil); o.add(.oval, at: o.place(CGRect(x: 50, y: 50, width: 300, height: 300), ScreenMap(app: "", window: "", display: b, size: b.size, elements: [])), anchor: nil, text: ""); o.endSketch()
            print("sketch: ", left())
            if let id = m.sketches.first?.id { o.remove(id) }
            print("after X:", left())
            o.card(.right, ["Notes", "A point"], in: b)
            print("card:   ", left())
            if let id = m.pins.values.first?.id { o.remove(id) }
            print("after X:", left())
            exit(0)
        case "--say-test":
            // Two replies and a late drawing, kept in memory. Prints what a person would see and when.
            Task {
                let o = Overlay(ax: AXReader(), stream: ScreenStream(), hidden: true), t0 = Date(), b = CGDisplayBounds(CGMainDisplayID())
                let target = CGRect(x: b.minX + 300, y: b.maxY - 300, width: 120, height: 30)
                o.say("The export button is down here.")
                o.say("Press it to save a copy.")
                var last = ""
                while Date().timeIntervalSince(t0) < 9 {
                    let t = Date().timeIntervalSince(t0)
                    if t > 0.3, o.model.marks.isEmpty { o.add(.circle, at: target, anchor: nil, text: "") }
                    let now = o.model.bubble.map { "\($0.text) at \(Int($0.origin.x)),\(Int($0.origin.y))\($0.rect.intersects(target) ? " COVERS TARGET" : "")" } ?? "nothing"
                    if now != last { last = now; print(String(format: "%.1f s  ", t) + now) }
                    try? await Task.sleep(for: .milliseconds(20))
                }
                exit(0)
            }
        case "--draw-demo":
            let o = app.agent.overlay, b = CGDisplayBounds(CGMainDisplayID())
            func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect { CGRect(x: b.minX + x, y: b.minY + y, width: w, height: h) }
            o.add(.circle, at: r(300, 260, 150, 50), anchor: nil, text: "Start here")
            o.color("green", nil); o.add(.box, at: r(620, 260, 200, 70), anchor: nil, text: "Then fill this in")
            o.color("blue", nil); o.add(.arrow, at: r(1200, 420, 120, 40), anchor: nil, text: "Save")
            o.color("yellow", nil); o.add(.highlight, at: r(300, 480, 260, 24), anchor: nil, text: "")
            o.color("white", "black"); o.add(.note, at: r(300, 560, 0, 0), anchor: nil, text: "A note with your own colours")
            o.color("red", nil); o.add(.write, at: r(700, 560, 0, 0), anchor: nil, text: "Writing on the screen")
            o.add(.underline, at: r(700, 600, 330, 10), anchor: nil, text: "")
            o.line((0..<40).map { CGPoint(x: b.minX + 300 + CGFloat($0) * 18, y: b.minY + 760 + sin(CGFloat($0) / 3) * 30) })
            o.movePointer(CGPoint(x: b.minX + 720, y: b.minY + 300), 0)
            Task { try? await Task.sleep(for: .seconds(value(1).flatMap(Double.init) ?? 8)); exit(0) }
        case "--listen":
            Task {
                let v = app.voice, t0 = CFAbsoluteTimeGetCurrent()
                func ms() -> Int { Int((CFAbsoluteTimeGetCurrent() - t0) * 1000) }
                var loudest: Float = 0, file: AVAudioFile?
                if let path = value(2) { file = try? AVAudioFile(forWriting: URL(fileURLWithPath: path), settings: Microphone.format.settings) }
                v.onAudio = { try? file?.write(from: $0) }
                v.onUtterance = { print("[\(ms()) ms] SENT: \($0.text)\($0.others.map { "  /  " + $0 }.joined())") }
                await v.start()
                print("listening \(v.listening) to \(Microphone.name)")
                let end = t0 + (value(1).flatMap(Double.init) ?? 10)
                var shown = ""
                while CFAbsoluteTimeGetCurrent() < end {
                    loudest = max(loudest, v.level)
                    if v.partial != shown { shown = v.partial; print("[\(ms()) ms] hearing: \(shown)") }
                    try? await Task.sleep(for: .milliseconds(20))
                }
                print("loudest \(loudest)  problem \(v.problem ?? "none")")
                v.stop()
                exit(0)
            }
        case "--echo":
            Task {
                final class Meter: @unchecked Sendable { var sum: Float = 0, n = 0, changes = 0 }
                for cancelling in [false, true] {
                    let m = Meter()
                    let mic = Microphone(onAudio: { _, loud in m.sum += loud * loud; m.n += 1 }, onChange: { m.changes += 1 })
                    do { try mic.start(cancelling: cancelling) } catch { print("failed:", error); continue }
                    func measure(_ s: Double) async -> Float {
                        m.sum = 0; m.n = 0
                        try? await Task.sleep(for: .seconds(s))
                        return m.n == 0 ? -1 : (m.sum / Float(m.n)).squareRoot()
                    }
                    try? await Task.sleep(for: .seconds(1))
                    let quiet = await measure(1)
                    let p = Process()
                    p.executableURL = URL(fileURLWithPath: "/usr/bin/afplay")
                    p.arguments = [args[1]]
                    try? p.run()
                    try? await Task.sleep(for: .seconds(0.8))
                    let playing = await measure(3)
                    p.terminate()
                    mic.stop()
                    print("cancelling \(cancelling): quiet \(quiet), playing \(playing), device changes \(m.changes)")
                    try? await Task.sleep(for: .seconds(0.7))
                }
                exit(0)
            }
        case "--talk-key":
            Task {
                var seen: [String] = []
                let k = TalkKey(key: 80, modifiers: [.maskControl, .maskAlternate, .maskShift, .maskCommand], typed: "")!
                let other = HotKey(TalkKey(key: 90, modifiers: k.modifiers, typed: "")!, pressed: { seen.append("wrong key") }, released: { seen.append("wrong key") })
                let hot = HotKey(k, pressed: { seen.append("down") }, released: { seen.append("up") })
                for kind in [kEventHotKeyPressed, kEventHotKeyReleased] {
                    var e: EventRef?
                    CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kind), 0, 0, &e)
                    var id = EventHotKeyID(signature: 0x54414E44, id: hot?.number ?? 0)
                    SetEventParameter(e, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), MemoryLayout<EventHotKeyID>.size, &id)
                    SendEventToEventTarget(e, GetApplicationEventTarget())
                }
                try? await Task.sleep(for: .milliseconds(200))
                print("claimed \(hot != nil && other != nil), heard \(seen), second claim refused \(HotKey(k, pressed: {}, released: {}) == nil)")
                exit(0)
            }
        case "--menu":
            Task {
                try? await app.settings.loadCatalog()
                @MainActor func choose(_ path: [String]) {
                    var menu = OptionsMenu.build(controller: app.panel, showsActivity: .constant(false))
                    for name in path {
                        guard let i = menu.items.firstIndex(where: { $0.title == name }) else { print("no", name); return }
                        if let sub = menu.items[i].submenu { menu = sub } else { menu.performActionForItem(at: i) }
                    }
                }
                @MainActor func show(_ menu: NSMenu, _ indent: String) {
                    for i in menu.items { print(indent + (i.isSeparatorItem ? "—" : (i.state == .on ? "✓ " : "") + i.title)); i.submenu.map { show($0, indent + "    ") } }
                }
                show(OptionsMenu.build(controller: app.panel, showsActivity: .constant(false)), "")
                // Chooses something, then puts everything back.
                let model = app.settings.model, provider = app.settings.provider, speed = app.settings.speed
                if let other = app.settings.modelChoices.last(where: { $0.id != model }) { choose(["Model", other.title]); print("model:", app.settings.model == other.id) }
                app.settings.model = model
                choose(["Action speed", ActionSpeed.allCases.last { $0 != speed }!.rawValue.capitalized]); print("speed:", app.settings.speed != speed)
                choose(["Use", ProviderKind.allCases.last { $0 != provider }!.title]); print("use:", app.settings.provider != provider)
                app.settings.provider = provider
                app.settings.speed = speed
                exit(0)
            }
        case "--rehearse":
            Task {
                let v = app.voice
                v.names = { ["Excalidraw", "FL Studio", "Vercel", "YouTube", "Notes", "Reverb"] }
                v.onUtterance = { print("SENT: \($0.text)\($0.others.map { "  /  " + $0 }.joined())") }
                for f in args.dropFirst() { print("-", (f as NSString).lastPathComponent); await v.rehearse(URL(fileURLWithPath: f)) }
                exit(0)
            }
        case "--wet-shots":
            // Strips of anything that moves, at fixed moments, on white, black and a picture: <folder> <picture> [name] [film]
            // With film, every frame over the picture is saved in <folder>/<name>.
            guard let dir = value(1), let photo = value(2).flatMap({ NSImage(contentsOfFile: $0) }) else { return false }
            func strip(_ name: String, _ size: CGSize, _ moments: [Double], @ViewBuilder _ view: (Double) -> some View) {
                if let only = value(3), only != name { return }
                let film = args.last == "film", frames = URL(fileURLWithPath: dir).appendingPathComponent(name)
                if film { try? FileManager.default.createDirectory(at: frames, withIntermediateDirectories: true) }
                var shots: [CGImage] = []
                for back in film ? 2..<3 : 0..<3 {
                    for (n, m) in (film ? Array(stride(from: moments[0].rounded(.down), to: moments.last! + 0.5, by: 1 / 30)) : moments).enumerated() {
                        let r = ImageRenderer(content: ZStack {
                            if back == 2 { Image(nsImage: photo).resizable().scaledToFill() } else { back == 0 ? Color.white : Color.black }
                            view(m).frame(width: size.width, height: size.height).environment(\.moment, m)
                        }.frame(width: size.width, height: size.height).clipped())
                        r.scale = 2
                        guard let i = r.cgImage else { continue }
                        if film { try? NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])?.write(to: frames.appendingPathComponent(String(format: "%03d.png", n))) } else { shots.append(i) }
                    }
                }
                if film { return }
                guard let image = Self.sheet(shots, across: moments.count) else { return }
                try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
            }
            strip("voice-quiet", CGSize(width: 160, height: 150), [0.08, 0.2, 0.35, 0.6, 1.4, 2.4]) { _ in VoiceBlob(level: 0) }
            strip("voice-loud", CGSize(width: 160, height: 150), [1, 1.08, 1.16, 1.24, 1.32, 1.4]) { m in VoiceBlob(level: 0.35 + 0.25 * Float(sin(m * 19))) }
            strip("voice-burst", CGSize(width: 290, height: 230), [0.03, 0.1, 0.2, 0.35, 0.55, 0.75]) { _ in
                let s = Splash(kind: .heard(CGPoint(x: 0, y: 0), 30))
                SplashView(splash: s, animate: true)
            }
            strip("close", CGSize(width: 620, height: 620), [0.02, 0.12, 0.2, 0.3, 0.4, 0.55, 0.85]) { _ in
                SplashView(splash: Splash(kind: .closed(CGRect(x: 0, y: 0, width: 260, height: 400), small: false)), animate: true)
            }
            strip("close-card", CGSize(width: 440, height: 380), [0.02, 0.15, 0.3, 0.42, 0.6]) { _ in
                SplashView(splash: Splash(kind: .closed(CGRect(x: 0, y: 0, width: 360, height: 260), small: true)), animate: true)
            }
            strip("ask", CGSize(width: 420, height: 180), [0, 0.05, 0.1, 0.15, 0.22, 0.3, 0.45, 0.9]) { m in
                Drip(size: CGSize(width: 380, height: 128), t: m).frame(width: 380, height: 128)
                    .shadow(color: .black.opacity(0.13), radius: 15, y: 5)
            }
            strip("answered", CGSize(width: 420, height: 180), [0.01, 0.08, 0.12, 0.16, 0.2, 0.24]) { _ in
                SplashView(splash: Splash(kind: .answered(CGRect(x: 0, y: 0, width: 380, height: 128))), animate: true)
            }
            strip("sent", CGSize(width: 430, height: 620), [0.05, 0.14, 0.2, 0.25, 0.28, 0.31]) { _ in
                SplashView(splash: Splash(kind: .sent(.zero)), animate: true)
            }
            strip("reply", CGSize(width: 260, height: 150), [0.05, 0.1, 0.16, 0.22, 0.28, 0.34, 0.45, 2]) { m in
                let b: Bubble = { var b = Bubble("Sent to Sam.", scale: 1); b.dark = true; b.from = CGPoint(x: b.size.width / 2, y: 120); return b }()
                BubbleView(bubble: b, hovered: false, animate: true, close: {}, moment: m)
            }
            strip("hello", Hello.size, [0.15, 0.3, 0.45, 0.6, 0.72, 0.8, 0.95, 1.12, 1.35, 1.6, 1.85]) { m in Hello(t: m) }
            strip("journey", CGSize(width: 640, height: 340), [0.05, 0.15, 0.22, 0.3, 0.4, 0.5]) { _ in
                ZStack(alignment: .topLeading) {
                    SplashView(splash: Splash(kind: .wiped(Ring.points(CGRect(x: 40, y: 60, width: 180, height: 26)), Palette.clay, 3)), animate: true).offset(x: 10, y: 40)
                    SplashView(splash: Splash(kind: .journey(CGPoint(x: 0, y: 0), CGPoint(x: 380, y: 220), Palette.clay, 3)), animate: true).offset(x: 160, y: 40)
                }
            }
            strip("spoken", CGSize(width: 390, height: 110), [100.1, 100.3, 100.6, 101, 101.6, 102.1, 102.25]) { m in
                let at = { (s: Double) in Date(timeIntervalSinceReferenceDate: s) }
                let s: Spoken = {
                    var s = Spoken()
                    for (when, words) in [(100, "Close"), (100.3, "Close calculate"), (100.6, "Close Calculator and open"), (101.2, "Close Calculator and open my kitchen notes")] where when <= m { s.hear(words, now: at(when)) }
                    if m > 102 { s.gone = at(102) }
                    s.tone = Tone(light: true, bare: m == 101)
                    return s
                }()
                SpokenView(spoken: s, level: { m == 101.6 ? 0 : 0.5 }, animate: true)
            }
            strip("steps", CGSize(width: 440, height: 170), [0.2, 0.55, 0.75, 1.2, 1.35, 1.6, 3.4, 3.8]) { m in
                let spots = [CGPoint(x: 40, y: 120), CGPoint(x: 215, y: 50), CGPoint(x: 390, y: 110)]
                ZStack(alignment: .topLeading) {
                    ForEach(0..<3, id: \.self) { i in
                        // Drawn oldest first, each on its own clock.
                        let since = m - Double(i) * 0.4 - (i > 0 ? 0.05 : 0), passed = i < 2 && m > 1.6 && m - Double(i) * 0.4 > 1.8
                        if since > 0 {
                            let d = StepDrop(number: i + 1, mark: UUID(), target: .zero, point: spots[i], born: .distantPast, from: nil, passed: passed ? .distantPast : nil)
                            StepDropView(drop: d, point: spots[i], from: i > 0 ? spots[i - 1] : nil, animate: true).environment(\.moment, passed ? 1.75 + (m - 3.4) * 0.5 : since)
                        }
                    }
                }
            }
            exit(0)
        case "--drawn":
            // Every drawing in a file of replies, saved as pictures in a folder.
            guard let source = value(1), let dir = value(2), let text = try? String(contentsOfFile: source, encoding: .utf8) else { return false }
            let codes = Markdown.parse(text).compactMap { b -> String? in if case .code(let l, let c) = b, Drawn.draws(l) { return c } else { return nil } }
            for (i, c) in codes.enumerated() {
                guard let d = Drawn.make(c, dark: args.last == "dark", born: .distantPast) else { print("cannot draw", i); continue }
                let r = ImageRenderer(content: DrawnView(drawn: d, animate: false).background(Color(d.paper)))
                r.scale = 2
                if let i2 = r.cgImage { try? NSBitmapImageRep(cgImage: i2).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(i).png")) }
            }
            exit(0)
        case "--chat-draw":
            Task { exit(await ChatTest.draws(app.settings) ? 0 : 1) }
        case "--chat-smooth":
            Task { await SmoothTest().chat(app.settings, only: value(1)); exit(0) }
        case "--chat-shots":
            guard let dir = value(1) else { return false }
            Task { await ChatTest.shots(dir, app.settings, only: value(2)); exit(0) }
        case "--chat-test": Task { exit(await ChatTest.talk(app.settings) ? 0 : 1) }
        case "--chat-bar": Task { exit(await ChatTest.bar(app.panel) ? 0 : 1) }
        case "--chat-more": Task { exit(await ChatTest.more(app.settings) ? 0 : 1) }
        case "--chat-web": Task { exit(await ChatTest.web(app.settings) ? 0 : 1) }
        case "--chat-work": Task { exit(await ChatTest.work(app.settings) ? 0 : 1) }
        case "--chat-keys": Task { exit(await ChatTest.keys(app.settings) ? 0 : 1) }
        case "--ui-shots":
            guard let dir = value(1) else { return false }
            Task {
                let a = app.agent
                // Made-up conversations, so nobody's own end up in a picture.
                let sample = Journal(folder: FileManager.default.temporaryDirectory.appendingPathComponent("tandem-sample-\(UUID().uuidString)"))
                sample.begin("open Notes and close Safari", about: "In Safari · Claude subscription, haiku · Tandem")
                sample.add("Did", "Opening Notes"); sample.add("Did", "Closing Safari"); sample.add("Finished", "total 160 ms")
                sample.begin("where is Export?", about: "In Preview · Claude subscription, haiku · Tandem")
                sample.add("Model wrote", "circle 14\ndone It’s in the File menu."); sample.add("Tandem said", "It’s in the File menu.")
                sample.add("⚑ FEEDBACK", "the bubble covered the menu")
                @MainActor func save(_ view: NSView, _ name: String) {
                    view.layoutSubtreeIfNeeded()
                    guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
                    view.cacheDisplay(in: view.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
                }
                for (look, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                    NSApp.appearance = NSAppearance(named: appearance)
                    a.message = ""
                    a.approval = nil
                    app.panel.preview(compact: true)
                    for (name, on, level) in [("listening", true, Float(0.5)), ("quiet", true, 0), ("working", false, 0)] {
                        a.phase = on ? .idle : .acting
                        app.voice.preview(on, level)
                        app.panel.view?.window?.appearance = NSAppearance(named: appearance)
                        try? await Task.sleep(for: .milliseconds(500))
                        if let v = app.panel.view { save(v, "bubble-\(name)-\(look)") }
                    }
                    app.voice.preview(false, 0)
                    a.phase = .idle
                    app.panel.preview(compact: false, tucked: true)
                    try? await Task.sleep(for: .milliseconds(500))
                    if let v = app.panel.view { save(v, "handle-\(look)") }
                    app.panel.preview(compact: false)
                    for state in ["idle", "working", "answer", "approval", "error", "long"] {
                        a.phase = state == "working" ? .acting : state == "approval" ? .approval : .idle
                        a.log = state == "working" ? [Agent.Entry(text: "Clicking “New Message”")] : []
                        a.isError = state == "error"
                        a.message = state == "long" ? String(repeating: "A long answer is easier to read in the panel, where it can scroll. ", count: 7) : state == "answer" ? "Your next meeting is at 3:00 PM with the design team. I circled it on the calendar." : state == "error" ? "Couldn’t reach Ollama. Is it running?" : ""
                        a.approval = state == "approval" ? "Click “Send” in Mail?" : nil
                        // Drawn without opening the panel, so whoever is using the Mac keeps the keyboard.
                        app.panel.view?.window?.appearance = NSAppearance(named: appearance)
                        try? await Task.sleep(for: .milliseconds(400))
                        if let v = app.panel.view { save(v, "panel-\(state)-\(look)") }
                    }
                    a.approval = nil; a.message = ""
                    try? await Task.sleep(for: .milliseconds(400))
                    app.panel.asked = Date()
                    a.approval = "Click “Send” in Mail?"
                    for i in 1...4 {
                        try? await Task.sleep(for: .milliseconds(i == 1 ? 5 : 55))
                        if let v = app.panel.view { save(v, "asking-\(i)-\(look)") }
                    }
                    a.approval = nil
                    for tab in args.contains("--panel-only") ? [] : ["model", "behavior", "memory", "permissions", "feedback"] {
                        let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(settings: app.settings, journal: sample, tab: tab)))
                        w.isReleasedWhenClosed = false
                        w.orderFrontRegardless()
                        try? await Task.sleep(for: .milliseconds(700))
                        if let v = w.contentView?.superview { save(v, "settings-\(tab)-\(look)") }
                        w.close()
                    }
                }
                sample.clear()
                try? FileManager.default.removeItem(at: sample.folder)
                exit(0)
            }
        default: return false
        }
        return true
    }
}
