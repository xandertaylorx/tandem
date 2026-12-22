import XCTest
@testable import TandemCore

final class FollowUpTests: XCTestCase {
    private func plan(_ s: String, drawing: Bool = false) -> [Instant.Action]? { Instant.plan(s, drawing: drawing) { $0 == "music" } }

    func testCloseThatMeansTheDrawingWhileThereIsOne() {
        for s in ["Okay, close that", "Close up.", "clear that", "Close it", "get rid of the diagram", "close the chart"] {
            XCTAssertEqual(plan(s, drawing: true), [.run([.clear])], s)
        }
        XCTAssertEqual(plan("Okay, close that"), [.run([.key("cmd+w")])])
        XCTAssertEqual(plan("close that tab", drawing: true), [.run([.key("cmd+w")])])
        XCTAssertEqual(plan("Close that top."), [.run([.key("cmd+w")])])
        XCTAssertNil(plan("clear this whiteboard", drawing: true))
        XCTAssertNil(plan("clear everything", drawing: true))
    }

    func testLetsPlayIsNotThePlayButton() {
        XCTAssertNil(plan("Let's play"))
        XCTAssertNil(plan("Let’s play."))
        XCTAssertEqual(plan("play"), [.run([.media(.play)])])
    }

    func testMisheardModelNames() {
        XCTAssertEqual(Aside.parse("Hi Chris.", asked: true), .model("haiku"))
        XCTAssertEqual(Aside.parse("Sonnet", asked: true), .model("sonnet"))
        XCTAssertNil(Aside.parse("Hi Chris."))
        XCTAssertNil(Aside.parse("Hello", asked: true))
        XCTAssertNil(Aside.parse("open Notes", asked: true))
    }

    func testCharts() {
        XCTAssertEqual(CommandParser.parse("chart 2001 1.44 | 2007: £2.00"),
                       .chart([.init(label: "2001", value: 1.44, text: "1.44"), .init(label: "2007", value: 2, text: "£2.00")], bars: false))
        XCTAssertEqual(CommandParser.parse("bars Rent and bills £1.2k | Food 300"),
                       .chart([.init(label: "Rent and bills", value: 1200, text: "£1.2k"), .init(label: "Food", value: 300, text: "300")], bars: true))
        XCTAssertEqual(CommandParser.parse("bars nothing here"), .prose("bars nothing here"))
    }

    func testFigures() {
        func p(_ s: String) -> Figure? { if case .figure(let f) = CommandParser.parse(s) { return f }; return nil }
        // Every kind reads back the same from the line that describes it.
        for s in ["pie Rent £900 | Food £300", "lines 2010, 2020 | UK 63, 67 | New Zealand 4.3, 5.1", "groups Q1, Q2 | 2024 £12k, £15k | 2025 £1,600, £18k",
                  "scatter Price, Range | Mini £30k, 250 | Leaf £28k, 168", "timeline 1957: Sputnik | March 2020: Lockdown, at home", "meter Storage 72% | Steps 8/10",
                  "versus Mac: Quiet, Fast | PC: Games", "venn Cats: Climb | Dogs: Bark | Both: Four legs", "mind Trip | Budget: £2,500, Cash | Food", "funnel Visited 12,000 | Paid 420",
                  "table Phone, Price | One, £799"] {
            XCTAssertEqual(p(s)?.line, s)
        }
        guard case .mind(_, let t)? = p("mind Trip | Budget: £2,500, Cash | Food") else { return XCTFail() }
        XCTAssertEqual(t[0].points, ["£2,500", "Cash"])
        guard case .meter(let m)? = p("meter Steps: 8/10 | Storage 72") else { return XCTFail() }
        XCTAssertEqual(m.map(\.value), [0.8, 0.72]); XCTAssertEqual(m[0].label, "Steps"); XCTAssertEqual(m[1].text, "72%")
        // A row with a figure missing is not drawn as if it were complete.
        for s in ["lines 2010, 2020 | UK 63", "pie Rent", "table of contents", "lines of code", "mind the gap", "versus nothing"] { XCTAssertEqual(CommandParser.parse(s), .prose(s)) }
    }

    func testTicks() {
        XCTAssertEqual(Ticks.round(0, 150), [0, 50, 100, 150])
        XCTAssertEqual(Ticks.text(2000, like: ChartPoint(label: "a", value: 12000, text: "£12k")), "£2k")
        XCTAssertEqual(Ticks.text(-0.5, like: ChartPoint(label: "a", value: 1.5, text: "$1.5")), "-$0.5")
    }

    func testCells() {
        XCTAssertEqual(CommandParser.parse("cells X - O | - X - | - - -"), .cells([["X", "", "O"], ["", "X", ""], ["", "", ""]]))
        XCTAssertEqual(CommandParser.parse("cells Plan, Price | Small, 5 pounds"), .cells([["Plan", "Price"], ["Small", "5 pounds"]]))
    }

    func testWhiteboards() {
        XCTAssertTrue(Whiteboard.isOne(app: "Google Chrome", window: "Excalidraw Whiteboard"))
        XCTAssertFalse(Whiteboard.isOne(app: "Google Chrome", window: "Miroslav’s homepage"))
        XCTAssertTrue(Whiteboard.meant(by: "And then draw on here, like make a whiteboard about it."))
        XCTAssertFalse(Whiteboard.meant(by: "sketch me a cat"))
        XCTAssertFalse(Whiteboard.meant(by: "draw it on the website\nUSER: sketch me a cat"))
    }
}
