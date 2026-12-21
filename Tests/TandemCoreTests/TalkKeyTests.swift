import XCTest
@testable import TandemCore

final class TalkKeyTests: XCTestCase {
    func testAModifierOnItsOwn() {
        let k = TalkKey.rightCommand
        XCTAssertTrue(k.isModifier)
        XCTAssertTrue(k.pressed(code: 54, flags: .maskCommand))
        XCTAssertTrue(k.pressed(code: 54, flags: [.maskCommand, .maskAlphaShift]))
        XCTAssertFalse(k.pressed(code: 55, flags: .maskCommand))
        XCTAssertFalse(k.pressed(code: 54, flags: []))
        XCTAssertFalse(k.pressed(code: 54, flags: [.maskCommand, .maskShift]))
        // Another app may be using right Ctrl.
        XCTAssertFalse(k.pressed(code: 62, flags: .maskControl))
        XCTAssertNil(TalkKey(modifier: 56))
    }

    func testAnyOtherKey() {
        XCTAssertEqual(TalkKey(key: 119, modifiers: [], typed: "")?.name, "End")
        XCTAssertEqual(TalkKey(key: 101, modifiers: .maskSecondaryFn, typed: "")?.name, "F9")
        XCTAssertEqual(TalkKey(key: 49, modifiers: [.maskAlternate, .maskShift], typed: " ")?.name, "⌥⇧Space")
        XCTAssertEqual(TalkKey(key: 2, modifiers: .maskCommand, typed: "d")?.name, "⌘D")
        // These would stop the keyboard from typing.
        XCTAssertNil(TalkKey(key: 2, modifiers: [], typed: "d"))
        XCTAssertNil(TalkKey(key: 49, modifiers: .maskShift, typed: " "))
        XCTAssertNil(TalkKey(key: 53, modifiers: .maskCommand, typed: ""))
    }

    func testIsRemembered() {
        let k = TalkKey(key: 42, modifiers: [.maskCommand, .maskAlternate], typed: "|")!
        XCTAssertEqual(TalkKey(saved: k.saved), k)
        XCTAssertNil(TalkKey(saved: "either"))
    }
}
