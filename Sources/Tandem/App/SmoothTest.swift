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
