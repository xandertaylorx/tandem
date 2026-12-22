import XCTest
@testable import TandemCore

final class OnShowTests: XCTestCase {
    func testAListSaysWhatIsOnIt() {
        let s = OnShow.board("Presents", notes: ["Ann: chocolate", "Bob: a scarf"])
        XCTAssertTrue(s.contains("card right Presents |"))
        XCTAssertTrue(s.contains("Ann: chocolate | Bob: a scarf"))
        XCTAssertTrue(OnShow.board("Tea", steps: ["Boil", "Pour"]).contains("Boil | Pour"))
    }

    func testOtherAppsAreNamed() {
        var m = ScreenMap(app: "Finder", window: "", display: .init(x: 0, y: 0, width: 100, height: 100), size: .init(width: 100, height: 100), elements: [])
        XCTAssertFalse(m.describe().contains("ALSO OPEN"))
        m.others = ["Notes", "Safari"]
        XCTAssertTrue(m.describe().contains("ALSO OPEN, not shown here: Notes, Safari"))
    }

    func testHalfASketchWaits() {
        XCTAssertTrue(Instant.unfinished("Sketch"))
        XCTAssertFalse(Instant.unfinished("sketch a cat"))
    }
}
