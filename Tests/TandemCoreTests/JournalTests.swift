import XCTest
@testable import TandemCore

final class JournalTests: XCTestCase {
    private var folder: URL!
    override func setUp() { folder = FileManager.default.temporaryDirectory.appendingPathComponent("journal-\(UUID().uuidString)") }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    func testEachDayGetsAFileAndTheMasterHasEverything() throws {
        let j = Journal(folder: folder), day = Date(timeIntervalSince1970: 1_800_000_000)
        j.begin("open Notes", about: "Safari", at: day)
        j.add("Did", "Opening Notes", at: day.addingTimeInterval(0.2))
        j.begin("close Safari", about: "Notes", at: day.addingTimeInterval(200_000))
        let files = j.files()
        XCTAssertEqual(files.count, 3)
        XCTAssertEqual(files[0], Journal.master)
        XCTAssertGreaterThan(files[1], files[2], "newest day first")
        XCTAssertFalse(j.read(files[1]).contains("Opening Notes"))
        XCTAssertTrue(j.read(files[2]).contains("- 0.2 s **Did** Opening Notes"))
        let all = j.read(Journal.master)
        XCTAssertTrue(all.contains("open Notes") && all.contains("close Safari"))
        let mode = try FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent(files[0]).path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600, "only the owner can read it")
    }

    func testLongTextIsFencedCutAndCleared() {
        let j = Journal(folder: folder)
        j.add("Model wrote", "say ```hi```\ndone")
        XCTAssertTrue(j.read(Journal.master).contains("  ````\n  say ```hi```\n  done\n  ````"))
        for i in 0..<50 { j.add("Did", "step \(i)") }
        let tail = j.read(Journal.master, limit: 200)
        XCTAssertTrue(tail.contains("step 49") && !tail.contains("step 10") && tail.hasPrefix("(Earlier"))
        j.clear()
        XCTAssertEqual(j.files(), [])
        j.add("Said", "again")
        XCTAssertEqual(j.files().count, 2)
    }

    func testFeedbackIsToldApartFromTasks() {
        XCTAssertEqual(Journal.feedback(in: "Feedback: the bubble was in the way"), "the bubble was in the way")
        XCTAssertEqual(Journal.feedback(in: "feedback, too slow"), "too slow")
        XCTAssertEqual(Journal.feedback(in: "That was wrong."), "That was wrong.")
        XCTAssertNil(Journal.feedback(in: "that was wrong, click the other one"))
        XCTAssertNil(Journal.feedback(in: "open the feedback form"))
        XCTAssertNil(Journal.feedback(in: "feedback form"))
        XCTAssertEqual(Journal.feedback(in: "Feedback the bubble was too big"), "the bubble was too big")
    }
}
