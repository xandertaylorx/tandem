import XCTest
@testable import TandemCore

/// Asks a real model for pictures. Off unless TANDEM_LIVE names a provider.
/// TANDEM_DRAWINGS=<folder> keeps what it wrote, ready for `Tandem --draw-file`.
final class LiveDrawingTests: XCTestCase {
    func testDrawsSmallClearPictures() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let kind = env["TANDEM_LIVE"].flatMap(ProviderKind.init) else { throw XCTSkip("set TANDEM_LIVE to run") }
        let map = ScreenMap(app: "Notes", window: "Notes", display: CGRect(x: 0, y: 0, width: 1440, height: 810), size: CGSize(width: 1440, height: 810), elements: [])
        func marks(_ c: [Command]) -> Int { c.filter { if case .mark = $0 { return true }; if case .area = $0 { return true }; if case .line = $0 { return true }; return false }.count }
        func board(_ c: [Command]) -> Bool { c.contains { if case .board = $0 { return true }; return false } }
        func steps(_ c: [Command]) -> Bool { c.contains { if case .flow(let n, _) = $0 { return (3...6).contains(n.count) }; return false } }
        func sketch(_ c: [Command]) -> Bool { c.contains { if case .sketch = $0 { return true }; return false } && marks(c) > 3 }
        let cases: [(String, String, ([Command]) -> Bool)] = [
            ("water", "draw a diagram of the water cycle", { board($0) && steps($0) }),
            ("web", "make a diagram of what happens when I open a website", { board($0) && steps($0) }),
            ("tree", "draw a diagram of how a company is organised, with a boss and three teams", { board($0) && (steps($0) || marks($0) > 3) }),
            ("cat", "sketch a cat", sketch),
            ("rocket", "draw a rocket", sketch),
            ("clock", "sketch a swiss railway clock", sketch),
        ]
        let passed = try await withThrowingTaskGroup(of: Bool.self) { group in
            for (name, request, expected) in cases {
                group.addTask {
                    let p = ProviderConfig(kind: kind, model: env["TANDEM_MODEL"] ?? "", key: env["TANDEM_KEY"] ?? "").make()
                    try await p.begin(system: Prompt.system(instructions: "", memory: [], guide: false))
                    var parser = CommandStream(), commands: [Command] = [], text = ""
                    for try await d in try await p.stream(Turn(text: "USER: \(request)\nTEACHING MODE OFF. Follow the user's request.\n\(map.describe())")) { text += d; commands += parser.feed(d) }
                    commands += parser.finish()
                    await p.shutdown()
                    if let folder = env["TANDEM_DRAWINGS"] { try? text.write(toFile: "\(folder)/\(name).txt", atomically: true, encoding: .utf8) }
                    let ok = expected(commands)
                    print("\(ok ? "ok  " : "MISS") \(request) -> \(commands.count) commands")
                    return ok
                }
            }
            var n = 0
            for try await ok in group where ok { n += 1 }
            return n
        }
        XCTAssertGreaterThanOrEqual(passed, 5)
    }
}
