import XCTest
@testable import TandemCore

/// Talks to a real model. Off unless TANDEM_LIVE names a provider, for example:
///   TANDEM_LIVE=ollama TANDEM_MODEL=qwen3:4b-instruct swift test --filter LiveTests
final class LiveTests: XCTestCase {
    func testFollowsTheCommandFormat() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let kind = env["TANDEM_LIVE"].flatMap(ProviderKind.init) else { throw XCTSkip("set TANDEM_LIVE to run") }
        let p = ProviderConfig(kind: kind, model: env["TANDEM_MODEL"] ?? "", key: env["TANDEM_KEY"] ?? "").make()
        let names = ["Back", "Forward", "Search", "Wi-Fi", "Bluetooth", "Network", "Dark Mode", "Export", "Share", "Done"]
        let map = ScreenMap(app: "Demo", window: "Demo", display: CGRect(x: 0, y: 0, width: 1280, height: 720),
                            size: CGSize(width: 1280, height: 720), elements: names.enumerated().map {
            ScreenElement(id: $0 + 1, role: $1 == "Search" ? "field" : "button", label: $1, frame: CGRect(x: 100, y: 50 * $0 + 40, width: 90, height: 24))
        }, menus: ["File", "Edit", "View"])
        let cases: [(String, (Command) -> Bool)] = [
            ("click Bluetooth", { $0 == .click(.element(5), .single) }),
            ("circle the Export button on my screen", { if case .mark(.circle, .element(8), _) = $0 { return true }; return false }),
            ("search for printers", { if case .fill(.element(3), let s) = $0 { return s.lowercased().contains("printers") }; return false }),
            ("turn on dark mode", { $0 == .click(.element(7), .single) }),
            ("open the Calculator app", { if case .open(let s) = $0 { return s.lowercased().contains("calculator") }; return false }),
        ]
        try await p.begin(system: Prompt.system(instructions: "", memory: [], guide: false))
        var passed = 0
        for (request, expected) in cases {
            let start = CFAbsoluteTimeGetCurrent()
            var parser = CommandStream(), commands: [Command] = [], first = 0.0
            for try await d in try await p.stream(Turn(text: "USER: \(request)\n\(map.describe())")) {
                commands += parser.feed(d)
                if first == 0, !commands.isEmpty { first = CFAbsoluteTimeGetCurrent() - start }
            }
            commands += parser.finish()
            let total = CFAbsoluteTimeGetCurrent() - start
            let ok = commands.contains(where: expected)
            passed += ok ? 1 : 0
            print("\(ok ? "ok  " : "MISS") first command \(Int((first == 0 ? total : first) * 1000)) ms, total \(Int(total * 1000)) ms | \(request) -> \(commands)")
        }
        await p.shutdown()
        XCTAssertGreaterThanOrEqual(passed, 4)
    }
}
