import XCTest
@testable import TandemCore

final class ChatTests: XCTestCase {
    func testMarkdownPieces() {
        let source = "# Plan\nHello **you**\nagain\n\n- one\n  more\n    - deep\n2. two\n\n```swift\nlet a = 1\n\nlet b = 2\n```\n> said\n> twice\n\n| A | B |\n|---|:-:|\n| 1 | x \\| y |\n| 2 |\n\n---\nend"
        XCTAssertEqual(Markdown.parse(source), [
            .heading(1, "Plan"), .text("Hello **you**\nagain"), .item(0, "•", "one\nmore"), .item(2, "•", "deep"), .item(0, "2.", "two"),
            .code("swift", "let a = 1\n\nlet b = 2"), .quote("said\ntwice"), .table([["A", "B"], ["1", "x | y"], ["2", ""]]), .rule, .text("end"),
        ])
    }

    /// Every beginning of a reply has to be fit to show.
    func testHalfAReplyNeverFails() {
        let source = "Hi **there**\n\n| A | B |\n|---|---|\n| 1 | 2 |\n\n```py\nprint(1)\n```\n1. *x* `y`"
        for n in 0...source.count { _ = Markdown.parse(String(source.prefix(n))).count; _ = Markdown.tidy(String(source.prefix(n))) }
        XCTAssertEqual(Markdown.parse("```py\nprint("), [.code("py", "print(")])
        XCTAssertEqual(Markdown.tidy("so **bol"), "so **bol**")
        XCTAssertEqual(Markdown.tidy("so **bold*"), "so **bold**")
        XCTAssertEqual(Markdown.tidy("run `ls"), "run `ls`")
        XCTAssertEqual(Markdown.tidy("so **"), "so ")
        XCTAssertEqual(Markdown.tidy("so **bold**"), "so **bold**")
    }

    func testTitlesAndRequests() {
        XCTAssertEqual(Chat.title(for: " hi\nthere "), "hi there")
        XCTAssertEqual(Chat.title(for: "what is the best way to learn how to play the piano"), "what is the best way to learn how to play…")
        XCTAssertEqual(Chat.request("next", after: []), "next")
        let earlier: [Chat.Message] = [.init(role: .user, text: "my dog is Rex"), .init(role: .assistant, text: "Lovely")]
        let whole = Chat.request("his name?", after: earlier)
        XCTAssertTrue(whole.contains("User: my dog is Rex\n\nYou: Lovely"))
        XCTAssertTrue(whole.hasSuffix("his name?"))
        XCTAssertFalse(Chat.request("x", after: earlier, limit: 12).contains("Rex"))
    }

    func testChatsAreKeptPrivatelyAndDeleted() throws {
        let store = ChatStore(folder: FileManager.default.temporaryDirectory.appendingPathComponent("tandem-chats-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: store.folder) }
        XCTAssertEqual(store.load(), [])
        var old = Chat(), new = Chat()
        old.updated = Date(timeIntervalSince1970: 1_000); new.updated = Date(timeIntervalSince1970: 2_000)
        new.messages = [.init(role: .user, text: "hé")]
        try store.save(old); try store.save(new)
        XCTAssertEqual(store.load().map(\.id), [new.id, old.id])
        XCTAssertEqual(store.load().first, new)
        let mode = try FileManager.default.attributesOfItem(atPath: store.folder.appendingPathComponent(new.id.uuidString + ".json").path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
        try store.delete(new.id)
        XCTAssertEqual(store.load().map(\.id), [old.id])
    }

    func testGroups() {
        let now = Date(), days: [Double] = [0, 1, 3, 40]
        let chats: [Chat] = days.map { d in var c = Chat(); c.updated = Calendar.current.date(byAdding: .day, value: -Int(d), to: now)!; return c }
        XCTAssertEqual(Chat.grouped(chats, now: now).map(\.name), ["Today", "Yesterday", "This week", "Earlier"])
    }

    func testAskingForTheChatWindow() {
        XCTAssertEqual(Aside.parse("Open the chat window."), .chat)
        XCTAssertEqual(Aside.parse("chat mode"), .chat)
        XCTAssertNil(Aside.parse("open the chat with Sam"))
    }

    /// One change to how charts are described reaches the bar and the chat.
    func testTheBarAndTheChatDrawWithTheSameWords() {
        let bar = Prompt.system(instructions: "", memory: [], guide: false), chat = Chat.system(instructions: "", memory: [])
        for part in [Prompt.figures, Prompt.shapes, Prompt.method] { XCTAssertTrue(bar.contains(part)); XCTAssertTrue(chat.contains(part)) }
        // Every example in them can be drawn.
        for line in Prompt.figures.split(separator: "\n") {
            let verb = String(line.prefix { $0 != " " })
            if Figure.verbs.contains(verb) || ["flow", "cycle", "tree", "chart"].contains(verb) { XCTAssertNotNil(CommandParser.parse(line.components(separatedBy: "   ")[0]), String(line)) }
        }
    }
}
