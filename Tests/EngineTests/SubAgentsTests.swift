import XCTest
@testable import Engine

final class SubAgentsTests: XCTestCase {
    func testFolderNamesMatchClaudeCodes() {
        XCTAssertEqual(SubAgents.projectFolder("/Users/me/dev/my.app_v2", home: "/h"), "/h/.claude/projects/-Users-me-dev-my-app-v2")
    }

    func testModelNames() {
        XCTAssertEqual(SubAgents.modelName("claude-opus-5-5"), "Opus 5.5")
        XCTAssertEqual(SubAgents.modelName("claude-haiku-5-5-20261001"), "Haiku 5.5")
        XCTAssertEqual(SubAgents.modelName("gpt-x"), "gpt-x")
    }

    func testFindsTheSessionsAgentsSinceItStarted() throws {
        let home = NSTemporaryDirectory() + "subagents-" + UUID().uuidString
        defer { try? FileManager.default.removeItem(atPath: home) }
        let cwd = "/Users/me/dev/shop"
        let dir = SubAgents.projectFolder(cwd, home: home) + "/session-1/subagents"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        func write(_ id: String, _ meta: String, age: TimeInterval, logAge: TimeInterval) throws {
            let m = dir + "/agent-\(id).meta.json", l = dir + "/agent-\(id).jsonl"
            try meta.write(toFile: m, atomically: true, encoding: .utf8); try "{}".write(toFile: l, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-age)], ofItemAtPath: m)
            try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-logAge)], ofItemAtPath: l)
        }
        try write("a1", #"{"agentType":"general-purpose","description":"Build the cart","model":"claude-opus-5-5","worktreePath":"/nowhere/wt","worktreeBranch":"worktree-agent-a1"}"#, age: 600, logAge: 10)
        try write("b2", #"{"agentType":"Explore","description":"Find payment code"}"#, age: 300, logAge: 200)
        try write("old", #"{"description":"From an earlier session"}"#, age: 7200, logAge: 7000)
        try write("bad", "not json", age: 100, logAge: 100)

        let found = SubAgents.of(cwd: cwd, since: Date().addingTimeInterval(-3600), home: home, withGit: false)
        XCTAssertEqual(found.map(\.id), ["b2", "a1"]) // newest first, the earlier session's and the unreadable one left out
        XCTAssertEqual(found[1].task, "Build the cart"); XCTAssertEqual(found[1].model, "Opus 5.5"); XCTAssertEqual(found[1].branch, "worktree-agent-a1")
        XCTAssertTrue(found[1].working()); XCTAssertFalse(found[0].working())
        XCTAssertEqual(found[0].kind, "Explore")
        XCTAssertTrue(SubAgents.of(cwd: "/Users/me/dev/other", since: .distantPast, home: home).isEmpty)
    }

    func testLiveIfAsked() throws {
        guard let cwd = ProcessInfo.processInfo.environment["DEVTOP_LIVE_AGENTS"] else { throw XCTSkip("set DEVTOP_LIVE_AGENTS=<folder>") }
        for a in SubAgents.of(cwd: cwd, since: Date().addingTimeInterval(-3600)) {
            print("LIVE \(a.working() ? "working" : "done   ") \(a.task) · \(a.kind) · \(a.model ?? "-") · \(a.branch ?? "-") changed \(a.changed ?? -1) commits \(a.commits ?? -1)")
        }
    }
}
