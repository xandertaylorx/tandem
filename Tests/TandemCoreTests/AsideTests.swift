import XCTest
@testable import TandemCore

final class AsideTests: XCTestCase {
    func testTalkingToTandemAboutItself() {
        XCTAssertEqual(Aside.parse("Switch model."), .model(nil))
        XCTAssertEqual(Aside.parse("Can you switch your model to Haiku?"), .model("haiku"))
        XCTAssertEqual(Aside.parse("switch to Sonnet"), .model("sonnet"))
        XCTAssertEqual(Aside.parse("Haiku.", asked: true), .model("haiku"))
        XCTAssertNil(Aside.parse("Haiku."))
        XCTAssertNil(Aside.parse("write a haiku", asked: true))
        XCTAssertNil(Aside.parse("switch to Notes"))
        XCTAssertEqual(Aside.parse("Close yourself."), .hide)
        XCTAssertNil(Aside.parse("close this"))
        XCTAssertEqual(Aside.parse("Just do it for me."), .takeOver)
        XCTAssertNil(Aside.parse("do it again"))
    }

    func testConsent() {
        XCTAssertEqual(Aside.consent("Yes, go ahead."), true)
        XCTAssertEqual(Aside.consent("ok"), true)
        XCTAssertEqual(Aside.consent("No, no, no."), false)
        XCTAssertNil(Aside.consent("Jesus."))
        let rambling = "I didn't ask when it was, oh my Lord, yeah, go ahead."
        XCTAssertNil(Aside.consent(rambling))
        XCTAssertEqual(Aside.consent(rambling, lenient: true), true)
        XCTAssertNil(Aside.consent("no, open the other one, ok", lenient: true))
        XCTAssertNotEqual(Aside.consent("don't, do it", lenient: true), true)
    }

    func testHalfACommandIsNotOne() {
        let anything: (String) -> Bool = { _ in true }
        XCTAssertNil(Instant.plan("Close the", isApp: anything))
        XCTAssertNil(Instant.plan("open my", isApp: anything))
        XCTAssertNil(Instant.plan("close", isApp: anything))
        XCTAssertEqual(Instant.plan("close the Notes app", isApp: anything), [.quitApp("notes")])
        XCTAssertEqual(Instant.plan("Pause the video.", isApp: anything), [.run([.media(.play)])])
    }

    func testProseIsKeptApartFromSay() {
        XCTAssertEqual(CommandParser.parse("say Found it"), .say("Found it"))
        XCTAssertEqual(CommandParser.parse("The user wants a drawing."), .prose("The user wants a drawing."))
    }
}
