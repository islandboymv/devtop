import XCTest
@testable import Engine

final class AgentFixTests: XCTestCase {
    var root = ""
    override func setUpWithError() throws {
        root = NSTemporaryDirectory() + "fix-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: root + "/api", withIntermediateDirectories: true)
        try "console.log('hi')\n".write(toFile: root + "/server.js", atomically: true, encoding: .utf8)
        try ".env\n".write(toFile: root + "/.gitignore", atomically: true, encoding: .utf8)
        try "DB_PORT=3307\nAPP_KEY=secret\n".write(toFile: root + "/api/.env", atomically: true, encoding: .utf8)
        for a in [["init", "-q"], ["add", "-A"], ["-c", "user.name=t", "-c", "user.email=t@t", "commit", "-qm", "first"]] { XCTAssertNotNil(Checkpoint.git(root, a)) }
    }

    func testUndoPutsBackFilesAndIgnoredEnv() throws {
        let before = AgentFix.snapshot(root, id: "a")
        XCTAssertNotNil(before.commit)
        XCTAssertEqual(before.envFiles[root + "/api/.env"], "DB_PORT=3307\nAPP_KEY=secret\n")
        // The agent edits a file, adds one, and fixes the ignored .env.
        try "console.log('fixed')\n".write(toFile: root + "/server.js", atomically: true, encoding: .utf8)
        try "x\n".write(toFile: root + "/new.js", atomically: true, encoding: .utf8)
        try "DB_PORT=3306\nAPP_KEY=secret\n".write(toFile: root + "/api/.env", atomically: true, encoding: .utf8)
        let after = AgentFix.snapshot(root, id: "b")
        let changes = AgentFix.changes(root, from: before, to: after)
        XCTAssertEqual(Set(changes.map(\.path)), ["server.js", "new.js", "api/.env"])
        XCTAssertEqual(changes.first { $0.path == "new.js" }?.kind, .added)
        // The .env diff names the key but never shows a value.
        let d = AgentFix.diff(root, from: before, to: after, path: "api/.env")
        XCTAssertTrue(d.contains("+DB_PORT=…") && !d.contains("3306") && !d.contains("secret"))
        try AgentFix.undo(root, before: before, after: after)
        XCTAssertEqual(try String(contentsOfFile: root + "/server.js", encoding: .utf8), "console.log('hi')\n")
        XCTAssertFalse(FileManager.default.fileExists(atPath: root + "/new.js"))
        XCTAssertEqual(try String(contentsOfFile: root + "/api/.env", encoding: .utf8), "DB_PORT=3307\nAPP_KEY=secret\n")
        // The work tree and the branch are untouched by the snapshots themselves.
        XCTAssertEqual(Checkpoint.git(root, ["rev-list", "--count", "HEAD"])?.trimmingCharacters(in: .whitespacesAndNewlines), "1")
    }

    func testSnapshotWithoutGitStillKeepsEnv() throws {
        let plain = NSTemporaryDirectory() + "plain-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: plain, withIntermediateDirectories: true)
        try "A=1\n".write(toFile: plain + "/.env", atomically: true, encoding: .utf8)
        let s = AgentFix.snapshot(plain, id: "c")
        XCTAssertNil(s.commit)
        XCTAssertEqual(s.envFiles.count, 1)
    }

    func testPromptCarriesWhatDevtopKnows() {
        let p = AgentFix.prompt(.init(project: "shop", root: "/w/shop", part: "api", folder: "/w/shop/api", command: "php artisan serve --port=8100", port: 8100,
                                      finding: "MySQL on 3307 isn't running.", output: ["SQLSTATE[HY000] [2002] Connection refused"], problem: nil))
        XCTAssertTrue(p.contains("php artisan serve --port=8100"))
        XCTAssertTrue(p.contains("port 8100"))
        XCTAssertTrue(p.contains("MySQL on 3307"))
        XCTAssertTrue(p.contains("Connection refused"))
        XCTAssertTrue(p.contains("start_project tool (project shop, part api)"))
    }

    func testReadsClaudeStreamIntoSteps() {
        let edit = #"{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Edit","input":{"file_path":"/w/shop/.env"}}]}}"#
        XCTAssertEqual(AgentFix.read(edit, agent: .claude, root: "/w/shop").step, .init(.edit, "Edited .env"))
        let run = #"{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"composer install"}}]}}"#
        XCTAssertEqual(AgentFix.read(run, agent: .claude, root: "/w/shop").step, .init(.run, "Ran composer install"))
        let tool = #"{"type":"assistant","message":{"content":[{"type":"tool_use","name":"mcp__devtop__start_project","input":{"part":"api"}}]}}"#
        XCTAssertEqual(AgentFix.read(tool, agent: .claude, root: "/w/shop").step, .init(.check, "Devtop: start project · api"))
        let done = #"{"type":"result","is_error":false,"result":"DB_PORT was wrong."}"#
        XCTAssertEqual(AgentFix.read(done, agent: .claude, root: "/w/shop").result, "DB_PORT was wrong.")
        XCTAssertNil(AgentFix.read("not json", agent: .claude, root: "/").step)
        XCTAssertEqual(AgentFix.read("thinking…", agent: .codex, root: "/").step, .init(.say, "thinking…"))
    }

    func testAgentsRunWithoutAWindow() {
        let c = AgentCLI.claude.arguments(prompt: "fix", devtop: "/A/devtop")
        XCTAssertEqual(c.prefix(2), ["-p", "fix"])
        XCTAssertTrue(c.contains("acceptEdits"))
        XCTAssertTrue(c.joined(separator: " ").contains("Bash(composer:*)"))
        XCTAssertTrue(c.contains(#"{"mcpServers":{"devtop":{"command":"/A/devtop","args":["mcp"]}}}"#))
        XCTAssertEqual(AgentCLI.codex.arguments(prompt: "fix", devtop: nil), ["exec", "--full-auto", "--skip-git-repo-check", "fix"])
    }
}
