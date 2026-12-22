import XCTest
@testable import TandemCore

final class ShellTests: XCTestCase {
    private final class Shown: @unchecked Sendable {
        let lock = NSLock(); var screen: TerminalScreen
        init(_ r: Int, _ c: Int) { screen = TerminalScreen(rows: r, columns: c) }
        func feed(_ d: Data) { lock.withLock { screen.feed(d) } }
        var text: String { lock.withLock { screen.text(last: 100) } }
    }

    /// The shell has to know how wide it is from the start, or its own tidying up goes wrong.
    func testTheShellKnowsItsSize() async throws {
        for columns in [48, 132] {
            let shown = Shown(20, columns)
            let s = try ShellSession(folder: NSTemporaryDirectory(), rows: 20, columns: columns, heard: { shown.feed($0) }, ended: {})
            defer { s.stop() }
            for _ in 0..<60 where shown.text.isEmpty { try await Task.sleep(for: .milliseconds(50)) }
            try await Task.sleep(for: .milliseconds(500))
            s.send(Array("stty size; echo cols=$COLUMNS\r".utf8))
            for _ in 0..<40 where !shown.text.contains("cols=\(columns)") { try await Task.sleep(for: .milliseconds(100)) }
            XCTAssertTrue(shown.text.contains("20 \(columns)"), shown.text)
            XCTAssertFalse(shown.text.split(separator: "\n").contains { $0.trimmingCharacters(in: .whitespaces) == "%" }, shown.text)
        }
    }
}
