import XCTest
@testable import TandemCore

final class TalkKeyTests: XCTestCase {
    func testRightHandKeysOnTheirOwn() {
        XCTAssertTrue(TalkKey.either.pressed(code: 62, flags: .maskControl))
        XCTAssertTrue(TalkKey.either.pressed(code: 54, flags: .maskCommand))
        XCTAssertTrue(TalkKey.option.pressed(code: 61, flags: .maskAlternate))
        // Caps Lock being on changes nothing.
        XCTAssertTrue(TalkKey.either.pressed(code: 62, flags: [.maskControl, .maskAlphaShift]))
        // The left keys, a key coming up, and combinations.
        XCTAssertFalse(TalkKey.either.pressed(code: 59, flags: .maskControl))
        XCTAssertFalse(TalkKey.either.pressed(code: 55, flags: .maskCommand))
        XCTAssertFalse(TalkKey.either.pressed(code: 62, flags: []))
        XCTAssertFalse(TalkKey.either.pressed(code: 62, flags: [.maskControl, .maskShift]))
        XCTAssertFalse(TalkKey.command.pressed(code: 62, flags: .maskControl))
    }
}
