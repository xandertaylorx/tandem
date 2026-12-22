import XCTest
@testable import TandemCore

final class WorkTests: XCTestCase {
    private var folder: URL!
    private var work: Workspace!
    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("tandem-work-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("src"), withIntermediateDirectories: true)
        try "one\ntwo\nthree\n".write(to: folder.appendingPathComponent("src/a.txt"), atomically: true, encoding: .utf8)
        work = try Workspace(folder.path)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    func testDeedsAreFoundInAReply() {
        let reply = "I’ll look first.\n<do-read path=\"a.ts\" from=\"2\" to=\"9\"/>\n<do-run>npm test -- --grep \"a > b\"</do-run>\n<do-edit path=\"a.ts\">\n<old>\n  x < 1\n</old>\n<new>\n  x > 1\n</new>\n</do-edit>\n<do-write path=\"b.md\">\nhi\n\n</do-write>\nand then"
        XCTAssertEqual(Deed.split(reply), [
            .words("I’ll look first."), .deed(.read("a.ts", from: 2, to: 9)), .deed(.run("npm test -- --grep \"a > b\"")),
            .deed(.edit("a.ts", old: "  x < 1", new: "  x > 1")), .deed(.write("b.md", "hi\n\n")), .words("and then"),
        ])
        XCTAssertEqual(Deed.split("Use the <do-run> tag."), [.words("Use the <do-run> tag.")])
        XCTAssertEqual(Deed.split("```xml\n<do-list>.</do-list>\n```"), [.deed(.list("."))])
        XCTAssertEqual(Deed.split("ok\n<do-write path=\"x.js\">\nlet a"), [.words("ok"), .unfinished("write", "x.js")])
        XCTAssertEqual(Deed.split("ok\n<do"), [.words("ok")])
        XCTAssertEqual(Deed.split("<do-folder new=\"yes\">~/Desktop/x</do-folder>"), [.deed(.folder("~/Desktop/x", new: true))])
        for n in 0...reply.count { _ = Deed.split(String(reply.prefix(n))) }
    }

    func testNothingLeadsOutOfTheFolder() throws {
        try FileManager.default.createSymbolicLink(atPath: folder.path + "/out", withDestinationPath: "/etc")
        try FileManager.default.createSymbolicLink(atPath: folder.path + "/broken", withDestinationPath: "/tmp/not-there-\(UUID().uuidString)")
        for p in ["../x", "/etc/hosts", "out/hosts", "src/../../x", "~/x", "out/new.txt", "broken"] {
            XCTAssertThrowsError(try work.locate(p), p)
            XCTAssertThrowsError(try work.plan(.write(p, "x")), p)
        }
        XCTAssertNoThrow(try work.locate("src/new/deep.txt"))
        XCTAssertThrowsError(try work.plan(.write(".git/hooks/pre-commit", "x")))
        XCTAssertThrowsError(try work.plan(.write(".GIT/config", "x")))
        for p in ["/", NSHomeDirectory(), "~/Library", "~/.ssh", "/etc"] { XCTAssertThrowsError(try Workspace(p), p) }
    }

    func testEditingAndUndoing() throws {
        let edit = try work.plan(.edit("src/a.txt", old: "two", new: "2"))
        try work.apply(edit)
        XCTAssertEqual(try work.read("src/a.txt"), "one\n2\nthree")
        XCTAssertThrowsError(try work.apply(edit))
        XCTAssertThrowsError(try work.plan(.edit("src/a.txt", old: "nope", new: "x")))
        XCTAssertThrowsError(try work.plan(.edit("src/a.txt", old: "e", new: "x")))
        XCTAssertEqual(Workspace.undo([edit]), [])
        XCTAssertEqual(try work.read("src/a.txt"), "one\ntwo\nthree")
        XCTAssertEqual(Workspace.undo([edit]), ["a.txt"])
        XCTAssertEqual(try work.read("src/a.txt", from: 2, to: 2), "(lines 2 to 2 of 3)\ntwo")
        XCTAssertEqual(try work.search("TWO", in: "."), "src/a.txt:2: two")
    }

    func testSecretsAndHarmlessCommands() {
        for p in [".env", "a/.env.local", "x.pem", "deep/id_rsa", ".aws/config", "credentials.json"] { XCTAssertTrue(Workspace.isSecret(p), p) }
        for p in [".env.example", "keys.ts", "environment.swift"] { XCTAssertFalse(Workspace.isSecret(p), p) }
        for c in ["ls", "ls -la src", "git status", "git log --oneline -5", "git diff --stat"] { XCTAssertTrue(Commands.isHarmless(c), c) }
        for c in ["ls; rm x", "ls ..", "ls /", "ls ~", "git diff --output=x", "git push", "git branch -D x", "git log $(x)", "ls\nrm x", "cat .env", "git -c x status", "npm test", "ls > x"] { XCTAssertFalse(Commands.isHarmless(c), c) }
    }

    func testDiffs() {
        let d = Diff.lines("a\nb\nc\nd\ne\nf\ng\n", "a\nb\nc\nX\ne\nf\ng\n")
        XCTAssertEqual(d.lines, ["@", " b", " c", "-d", "+X", " e", " f"])
        XCTAssertEqual([d.added, d.removed], [1, 1])
        XCTAssertEqual(Diff.lines("", "a\nb\n").lines, ["+a", "+b"])
        XCTAssertEqual(Diff.lines("a\n", "").removed, 1)
        XCTAssertEqual(Diff.lines("a\n", "a\n").lines, [])
    }

    func testChangesInGit() async throws {
        let none = work.changes()
        XCTAssertNil(none)
        _ = try await Spawn.shell("git init -q . && git add . && git -c user.name=t -c user.email=t@t commit -qm a && echo four >> src/a.txt && echo hi > 'new one.txt' && echo K=1 > .env", in: folder.path)
        let c = work.changes() ?? []
        XCTAssertEqual(Set(c.map(\.path)), ["src/a.txt", "new one.txt", ".env"])
        XCTAssertEqual(c.first { $0.path == "src/a.txt" }?.lines, ["@", " two", " three", "+four"])
        XCTAssertEqual(c.first { $0.path == ".env" }?.lines, ["@"])
        XCTAssertEqual(c.first { $0.path == "new one.txt" }?.isNew, true)
    }

    func testFindingFolders() throws {
        for p in ["my-shop", "other/My Shop", "shopping", "node_modules/my-shop"] { try FileManager.default.createDirectory(atPath: folder.path + "/" + p, withIntermediateDirectories: true) }
        XCTAssertEqual(Workspace.find("my shop", in: [folder.path]).map { String($0.dropFirst(folder.path.count + 1)) }, ["my-shop", "other/My Shop"])
        XCTAssertEqual(Workspace.find("shoppin", in: [folder.path]).count, 1)
        XCTAssertEqual(Workspace.find("nothing like it", in: [folder.path]), [])
    }

    func testCommands() async throws {
        let ok = try await Spawn.shell("echo out; echo err >&2; exit 3", in: folder.path)
        XCTAssertEqual(ok.output, "out\nerr\n"); XCTAssertEqual(ok.status, 3)
        let began = Date()
        let slow = try await Spawn.shell("sleep 30 & sleep 30", in: folder.path, limit: 0.5)
        XCTAssertTrue(slow.timedOut)
        let left = try await Spawn.shell("sleep 30 & echo started", in: folder.path)
        XCTAssertEqual(left.output, "started\n")
        let t = Task { try await Spawn.shell("sleep 30", in: folder.path) }
        try await Task.sleep(for: .milliseconds(200))
        t.cancel()
        _ = try await t.value
        XCTAssertLessThan(Date().timeIntervalSince(began), 8)
        let long = try await Spawn.shell("seq 1 20000", in: folder.path).output
        XCTAssertTrue(long.hasPrefix("1\n2\n") && long.hasSuffix("20000\n") && long.count < 25_000)
    }

    // MARK: Terminal

    private func screen(_ s: String, _ r: Int = 4, _ c: Int = 10) -> TerminalScreen { var t = TerminalScreen(rows: r, columns: c); t.feed(Array(s.utf8)); return t }

    func testTerminalText() {
        XCTAssertEqual(screen("hello\r\nworld").text(last: 9), "hello\nworld")
        XCTAssertEqual(screen("abcdefghijKL").text(last: 9), "abcdefghij\nKL")
        XCTAssertEqual(screen("one\rtwo\u{8}O").text(last: 9), "twO")
        XCTAssertEqual(screen("a\r\nb\r\nc\r\nd\r\ne\r\nf").text(last: 9), "a\nb\nc\nd\ne\nf")
        XCTAssertEqual(screen("abc\u{1B}[2D\u{1B}[K").text(last: 9), "a")
        XCTAssertEqual(screen("x\u{1B}[2J\u{1B}[Hnew").text(last: 9), "new")
        XCTAssertEqual(screen("\u{1B}]0;my title\u{7}ok").title, "my title")
        XCTAssertEqual(screen("héllo 日本").text(last: 9), "héllo 日本")
        XCTAssertEqual(screen("sh\u{1B}[?1049hvim\u{1B}[?1049l$").text(last: 9), "sh$")
        XCTAssertEqual(screen("1\r\n2\r\n3\u{1B}[1;2r\u{1B}[2;1H\n").text(last: 9), "1\n2\n\n3")
        let t = screen("\u{1B}[1;31mr\u{1B}[38;2;1;2;3mg\u{1B}[48;5;200mb\u{1B}[0mn")
        XCTAssertEqual(t.lines[0][0].style.fore, .palette(1)); XCTAssertTrue(t.lines[0][0].style.bold)
        XCTAssertEqual(t.lines[0][1].style.fore, .rgb(1, 2, 3)); XCTAssertEqual(t.lines[0][2].style.back, .palette(200))
        XCTAssertEqual(t.lines[0][3].style, .init())
        XCTAssertEqual(screen("ab\u{1B}[6n").replies, Array("\u{1B}[1;3R".utf8))
    }

    /// Whatever a program writes, at whatever size, the terminal has to survive it.
    func testTerminalSurvivesNonsense() {
        var rng = SystemRandomNumberGenerator()
        let bits = ["\u{1B}[", "\u{1B}", ";", "?", "9999", "3", "H", "J", "K", "L", "M", "P", "@", "X", "S", "T", "r", "m", "h", "l", "A", "B", "日", "é", "a", "\n", "\r", "\t", "\u{8}", "1049", "4", "👩‍💻"]
        for _ in 0..<300 {
            var t = TerminalScreen(rows: Int.random(in: 1...8), columns: Int.random(in: 1...12))
            for _ in 0..<200 {
                t.feed(Array(bits.randomElement(using: &rng)!.utf8)); t.feed([UInt8.random(in: 0...255)])
                if Int.random(in: 0..<20) == 0 { t.resize(rows: Int.random(in: 1...9), columns: Int.random(in: 1...14)) }
                XCTAssertTrue(t.lines.count == t.rows && t.lines.allSatisfy { $0.count == t.columns } && (0..<t.rows).contains(t.row) && (0..<t.columns).contains(t.column))
            }
        }
    }

    func testARealShell() async throws {
        final class Box: @unchecked Sendable { let lock = NSLock(); var t = TerminalScreen(rows: 24, columns: 80); var over = false }
        let box = Box()
        let s = try ShellSession(folder: folder.path, rows: 24, columns: 80, heard: { d in box.lock.withLock { box.t.feed(d) } }, ended: { box.lock.withLock { box.over = true } })
        func wait(_ what: String, _ ok: (TerminalScreen) -> Bool) async throws {
            for _ in 0..<100 { if box.lock.withLock({ ok(box.t) }) { return }; try await Task.sleep(for: .milliseconds(40)) }
            XCTFail(what + "\n" + box.lock.withLock { box.t.text(last: 40) })
        }
        s.send(Array("tty; echo $((20+22)) in $(basename $PWD)\r".utf8))
        try await wait("runs commands") { $0.text(last: 40).contains("42 in tandem-work") && $0.text(last: 40).contains("/dev/ttys") }
        s.send(Array("sleep 60\r".utf8)); try await Task.sleep(for: .milliseconds(400)); s.send([3])
        s.send(Array("echo back$((1+1))\r".utf8))
        try await wait("Control-C stops a command") { $0.text(last: 40).contains("back2") }
        s.resize(rows: 10, columns: 50)
        s.send(Array("stty size\r".utf8))
        try await wait("is told its size") { $0.text(last: 40).contains("10 50") }
        s.send(Array("exit\r".utf8))
        for _ in 0..<100 { if box.lock.withLock({ box.over }) { return }; try await Task.sleep(for: .milliseconds(40)) }
        XCTFail("ends")
    }
}
