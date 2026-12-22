import AppKit
import QuartzCore
import SwiftUI
import TandemCore

/// Development only: plays each animation at full size in a window that can hardly be seen, and counts the frames that came late.
@MainActor
final class SmoothTest: NSObject {
    private var last = 0.0, period = 1.0 / 60
    private var gaps: [Double] = [], work: [Double] = [], woke = 0.0
    private var window: NSWindow!

    @objc private func tick(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        period = link.targetTimestamp - link.timestamp
        if last > 0 { gaps.append(now - last) }
        last = now
    }

    func run(only: String?) async {
        let screen = NSScreen.main!, b = Displays.flip(screen.frame)
        window = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.backgroundColor = .clear; window.isOpaque = false; window.hasShadow = false; window.ignoresMouseEvents = true
        window.level = .screenSaver; window.alphaValue = 0.004; window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        // How long the main thread is busy each time it wakes.
        let watch = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue, true, 0) { [unowned self] _, what in
            MainActor.assumeIsolated {
                if what == .afterWaiting { woke = CACurrentMediaTime() } else if woke > 0 { work.append(CACurrentMediaTime() - woke); woke = 0 }
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), watch, .commonModes)
        let years = (2010...2025).map { ChartPoint(label: "\($0)", value: 1.2 + 0.4 * abs(sin(Double($0))), text: String(format: "%.2f", 1.2 + 0.4 * abs(sin(Double($0))))) }
        let area = CGRect(x: b.minX + 200, y: b.minY + 120, width: b.width - 400, height: b.height - 240)
        let all: [(String, Double, (Overlay) -> Void)] = [
            ("nothing", 1, { _ in }),
            ("line chart", 2.4, { $0.board("Pounds", in: area, on: b, nil); $0.chart(years, bars: false) }),
            ("bars", 2.4, { $0.board("Pounds", in: area, on: b, nil); $0.chart(years, bars: true) }),
            ("pie", 2.4, { $0.board("Shares", in: area, on: b, nil); $0.figure(.pie(Array(years.prefix(5)))) }),
            ("mind map", 2.4, { $0.board("Trip", in: area, on: b, nil); $0.figure(.mind("Trip", ["One", "Two", "Three", "Four", "Five"].map { Topic(name: $0, points: ["First", "Second"]) })) }),
            ("cycle", 3, { $0.board("Water", in: area, on: b, nil); $0.flow(["Sea", "Clouds", "Rain", "Rivers", "Lakes"], .cycle) }),
            ("flow", 3, { $0.board("Steps", in: area, on: b, nil); $0.flow(["One", "Two", "Three", "Four", "Five", "Six"], .flow) }),
            ("circle", 1.4, { $0.add(.circle, at: CGRect(x: 600, y: 400, width: 300, height: 60), anchor: nil, text: "Here") }),
            ("reply", 2.4, { var r = Bubble("Here it is as bars. The figures are from memory, so check them against a source.", scale: 1.15); r.origin = CGPoint(x: 700, y: 500); r.dark = true; $0.model.bubble = r }),
            ("close app", 1.2, { $0.play(.closed(CGRect(x: 400, y: 200, width: 900, height: 600), small: false)) }),
            ("words", 2, { o in o.model.level = { 0.4 }; var s = Spoken(); s.beside = CGRect(x: 900, y: 40, width: 76, height: 60); s.hear("Close Calculator and open my kitchen notes please"); o.model.spoken = s }),
        ]
        print("animation     frames  late  drawn/s  uneven   worst   busy avg   busy worst (ms)")
        for (name, time, play) in all where only == nil || only == name {
            let o = Overlay(ax: AXReader(), stream: ScreenStream(), hidden: true)
            window.contentView = NSHostingView(rootView: OverlayView(model: o.model, origin: b.origin, size: b.size, remove: { _ in }))
            window.orderFrontRegardless()
            await measure(name, time) { play(o) }
        }
        for (name, level) in [("voice drop", Float(0.4))] where only == nil || only == name {
            window.contentView = NSHostingView(rootView: VoiceBlob(level: level))
            await measure(name, 2) {}
        }
        window.close()
    }

    /// The same for the chat window.
    func chat(_ settings: Settings, only: String?) async {
        let screen = NSScreen.main!
        window = NSPanel(contentRect: NSRect(x: screen.frame.midX - 620, y: screen.frame.midY - 400, width: 1240, height: 800), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.level = .screenSaver; window.alphaValue = 0.004; window.ignoresMouseEvents = true; window.hasShadow = false
        let watch = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue, true, 0) { [unowned self] _, what in
            MainActor.assumeIsolated {
                if what == .afterWaiting { woke = CACurrentMediaTime() } else if woke > 0 { work.append(CACurrentMediaTime() - woke); woke = 0 }
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), watch, .commonModes)
        func talk(_ n: Int, _ title: String) -> Chat {
            var c = Chat(); c.title = title
            for i in 0..<n { c.messages.append(.init(role: i % 2 == 0 ? .user : .assistant, text: i % 2 == 0 ? "Question \(i): how does this work?" : ChatTest.long(i))) }
            return c
        }
        let short = talk(4, "Short"), long = talk(200, "Long")
        let all: [(String, Double, (ChatModel) -> Void)] = [
            ("nothing", 1, { $0.preview([short], short.id) }),
            ("welcome", 2, { $0.preview([short], nil) }),
            ("send", 1.4, { var c = short; let q = Chat.Message(role: .user, text: "And what about this?"); c.messages.append(q); $0.preview([c], c.id, live: LiveReply(), fresh: q.id) }),
            ("send button", 1.2, { $0.preview([short], short.id); $0.draft = "Hello" }),
            ("long reply", 6, { let r = LiveReply(); $0.preview([short], short.id, live: r)
                Task { for i in 0..<60 { r.add(String(ChatTest.long(i).prefix(140)) + "\n\n"); try? await Task.sleep(for: .milliseconds(80)) } } }),
            ("drawing", 2.6, { let r = LiveReply(); $0.preview([short], short.id, live: r); r.add("Here.\n\n```draw\nboard Pounds\nchart 2015 1.53 | 2016 1.36 | 2017 1.29 | 2018 1.33 | 2019 1.28 | 2020 1.28 | 2021 1.38 | 2022 1.24\n```\n") }),
            ("long code", 5, { let r = LiveReply(); $0.preview([short], short.id, live: r)
                Task { r.add("Here.\n\n```swift\n"); for i in 0..<50 { r.add("/// Step \(i)\nfunc step\(i)(_ x: Int) -> String {\n    let y = x * \(i) // more\n    return \"Step \\(y)\"\n}\n"); try? await Task.sleep(for: .milliseconds(80)) } } }),
            ("open long", 1.6, { $0.preview([long, short], long.id) }),
        ]
        for i in 0..<3 {
            let t = CACurrentMediaTime()
            _ = Drawn.make("board Pounds\nchart 2015 1.5\(i) | 2016 1.36 | 2017 1.29 | 2018 1.33 | 2019 1.28", dark: false, born: .distantPast)
            print(String(format: "laying out a drawing: %.1f ms", (CACurrentMediaTime() - t) * 1000))
        }
        print("chat          frames  late  drawn/s  uneven   worst   busy avg   busy worst (ms)")
        for (name, time, play) in all where only == nil || only == name {
            let m = ChatModel(settings: settings, store: ChatStore(folder: FileManager.default.temporaryDirectory.appendingPathComponent("tandem-smooth-\(UUID().uuidString)")))
            m.preview([short], short.id)
            window.contentView = NSHostingView(rootView: ChatView(model: m, side: Side(), settings: settings, openSettings: {}))
            window.orderFrontRegardless()
            await measure(name, time) { play(m) }
        }
        window.close()
    }

    private func measure(_ name: String, _ time: Double, _ play: () -> Void) async {
        try? await Task.sleep(for: .milliseconds(250))
        let link = window.contentView!.displayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        (last, gaps, work) = (0, [], [])
        Beat.dates = []; Beat.on = true
        play()
        try? await Task.sleep(for: .seconds(time))
        link.invalidate()
        let late = gaps.reduce(0) { $0 + max(0, Int(($1 / period).rounded()) - 1) }, busy = work.filter { $0 > 0.0004 }
        // Frames drawn each second while moving, and how many of them came after a gap longer than one refresh.
        let d = Beat.dates.sorted(), steps = zip(d, d.dropFirst()).map { $1.timeIntervalSince($0) }.filter { $0 < 0.2 }, total = steps.reduce(0, +)
        print(String(format: "%@ %6d %5d %8.0f %7d %7.1f %10.1f %12.1f", name.padding(toLength: 13, withPad: " ", startingAt: 0), gaps.count, late, total > 0 ? Double(steps.count) / total : 0, steps.filter { $0 > period * 1.5 }.count, (gaps.max() ?? 0) * 1000,
                     busy.reduce(0, +) / Double(max(1, busy.count)) * 1000, (work.max() ?? 0) * 1000))
    }
}
