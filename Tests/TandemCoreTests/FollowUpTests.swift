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
