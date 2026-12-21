import XCTest
@testable import TandemCore

final class LiveViewTests: XCTestCase {
    /// A textured square on a noisy background, like a face or a game piece.
    private func frame(_ x: Int, _ y: Int, light: Int = 0) -> GrayFrame {
        let w = 320, h = 180
        var px = (0..<w * h).map { UInt8(min(255, 90 + ($0 * 7919 % 13) + light)) }
        for j in 0..<24 { for i in 0..<24 where x + i >= 0 && y + j >= 0 && x + i < w && y + j < h {
            px[(y + j) * w + x + i] = UInt8(min(255, ((i / 5 + j / 7) % 2 == 0 ? 210 : 30) + i + light))
        } }
        return GrayFrame(width: w, height: h, pixels: px)
    }

    func testDrawingStaysOnAMovingThing() throws {
        var t = try XCTUnwrap(Tracker(frame(40, 60), around: CGRect(x: 40, y: 60, width: 24, height: 24)))
        for i in 1...30 {
            let x = 40 + i * 6, y = 60 + Int(sin(Double(i) / 4) * 25)
            XCTAssertTrue(t.update(frame(x, y, light: i)), "step \(i)")
            XCTAssertEqual(t.center.x, CGFloat(x + 12), accuracy: 2, "step \(i)")
            XCTAssertEqual(t.center.y, CGFloat(y + 12), accuracy: 2, "step \(i)")
        }
    }

    func testStaysPutWhenTheThingIsGone() throws {
        var t = try XCTUnwrap(Tracker(frame(40, 60), around: CGRect(x: 40, y: 60, width: 24, height: 24)))
        XCTAssertFalse(t.update(frame(-100, -100)))
        XCTAssertEqual(t.center, CGPoint(x: 52, y: 72))
    }

    func testPlainBackgroundIsNotFollowed() {
        XCTAssertNil(Tracker(GrayFrame(width: 100, height: 100, pixels: .init(repeating: 80, count: 10_000)), around: CGRect(x: 30, y: 30, width: 20, height: 20)))
    }

    func testLiveCommands() {
        XCTAssertEqual(CommandParser.parse("count 3 | 2 | 1 | Go!"), .count(["3", "2", "1", "Go!"]))
        XCTAssertEqual(CommandParser.parse("pick ✊ rock | ✋ paper | ✌️ scissors"), .pick(["✊ rock", "✋ paper", "✌️ scissors"]))
        XCTAssertEqual(CommandParser.parse("pin score top-left You 1 - 0 Tandem"), .pin("score", .topleft, "You 1 - 0 Tandem"))
        XCTAssertEqual(CommandParser.parse("pin score top"), .pin("score", .top, ""))
        XCTAssertEqual(CommandParser.parse("tag 10,20,30,40 Sam"), .mark(.tag, .rect(CGRect(x: 10, y: 20, width: 30, height: 40)), "Sam"))
        XCTAssertEqual(CommandParser.parse("look"), .look(0))
        XCTAssertEqual(CommandParser.parse("look 1.5"), .look(1.5))
        XCTAssertEqual(CommandParser.parse("look at this"), .prose("look at this"))
        XCTAssertEqual(CommandParser.parse("watch 600 10"), .watch(600, every: 10))
        XCTAssertEqual(CommandParser.parse("watch out"), .prose("watch out"))
        XCTAssertEqual(CommandParser.parse("hold w 1.5"), .hold("w", 1.5))
        XCTAssertEqual(CommandParser.parse("click 12 shift"), .click(.element(12), .shift))
        XCTAssertEqual(CommandParser.parse("timer 5:00 Tea"), .timer(300, "Tea"))
        XCTAssertEqual(CommandParser.parse("type  and more "), .type(" and more "))
        XCTAssertEqual(CommandParser.parse("type \"quoted\""), .type("quoted"))
        XCTAssertNil(CommandParser.parse("<invoke name=\"bash\">"))
        XCTAssertNil(CommandParser.parse("</invoke>"))
        XCTAssertEqual(CommandParser.parse("timer soon"), .prose("timer soon"))
    }
}
