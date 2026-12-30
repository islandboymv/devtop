import XCTest
@testable import Engine

final class MCPServerTests: XCTestCase {
    let server = MCPServer(version: "1.0", instructions: "Hi", tools: [
        MCPTool("echo", "Says it back", properties: ["text": ["type": "string"]], required: ["text"]) { a in a.string("text") ?? "" },
        MCPTool("broken", "Fails", changes: true) { _ in throw ToolFailure("No such project.") },
    ])
    func reply(_ s: String) -> [String: Any]? {
        server.handle(s).flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
    }

    func testInitializeAgreesOnAVersion() {
        let r = reply(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26"}}"#)?["result"] as? [String: Any]
        XCTAssertEqual(r?["protocolVersion"] as? String, "2025-03-26")
        XCTAssertEqual((r?["serverInfo"] as? [String: Any])?["name"] as? String, "devtop")
        XCTAssertNotNil((r?["capabilities"] as? [String: Any])?["tools"])
        let newer = reply(#"{"jsonrpc":"2.0","id":2,"method":"initialize","params":{"protocolVersion":"2099-01-01"}}"#)?["result"] as? [String: Any]
        XCTAssertEqual(newer?["protocolVersion"] as? String, MCPServer.versions[0])
    }

    func testNotificationsGetNoReply() {
        XCTAssertNil(server.handle(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#))
        XCTAssertNil(server.handle(""))
    }

    func testListsToolsWithSchemasAndHints() {
        let tools = (reply(#"{"jsonrpc":"2.0","id":"a","method":"tools/list"}"#)?["result"] as? [String: Any])?["tools"] as? [[String: Any]]
        XCTAssertEqual(tools?.map { $0["name"] as? String }, ["echo", "broken"])
        XCTAssertEqual((tools?[0]["inputSchema"] as? [String: Any])?["required"] as? [String], ["text"])
        XCTAssertEqual((tools?[1]["annotations"] as? [String: Any])?["readOnlyHint"] as? Bool, false)
    }

    func testCallsAToolAndReportsItsFailureAsAnAnswer() {
        let ok = reply(#"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"echo","arguments":{"text":"hello"}}}"#)?["result"] as? [String: Any]
        XCTAssertEqual(((ok?["content"] as? [[String: Any]])?.first)?["text"] as? String, "hello")
        XCTAssertEqual(ok?["isError"] as? Bool, false)
        let bad = reply(#"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"broken","arguments":{}}}"#)?["result"] as? [String: Any]
        XCTAssertEqual(bad?["isError"] as? Bool, true)
        XCTAssertEqual(((bad?["content"] as? [[String: Any]])?.first)?["text"] as? String, "No such project.")
    }

    func testAFieldTheToolDoesntHaveIsRefusedNotIgnored() {
        let r = reply(#"{"jsonrpc":"2.0","id":9,"method":"tools/call","params":{"name":"echo","arguments":{"text":"hi","loud":true}}}"#)?["result"] as? [String: Any]
        XCTAssertEqual(r?["isError"] as? Bool, true)
        let text = ((r?["content"] as? [[String: Any]])?.first)?["text"] as? String ?? ""
        XCTAssertTrue(text.contains("doesn't take loud") && text.contains("It takes: text") && text.contains("reconnect"), text)
    }

    func testUnknownThingsAreProtocolErrors() {
        XCTAssertEqual((reply(#"{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"nope"}}"#)?["error"] as? [String: Any])?["code"] as? Int, -32602)
        XCTAssertEqual((reply(#"{"jsonrpc":"2.0","id":6,"method":"resources/list"}"#)?["error"] as? [String: Any])?["code"] as? Int, -32601)
        XCTAssertEqual((reply("not json")?["error"] as? [String: Any])?["code"] as? Int, -32700)
    }
}

/// Limits on tool calls: how many at once, waits, one change at a time, and ids.
final class MCPLimitTests: XCTestCase {
    final class Gate: @unchecked Sendable {
        let lock = NSLock(); var open = false; var now = 0, most = 0
        func enter() { lock.lock(); now += 1; most = Swift.max(most, now); lock.unlock() }
        func leave() { lock.lock(); now -= 1; lock.unlock() }
        func hold() { while true { lock.lock(); let o = open; lock.unlock(); if o { return }; usleep(5_000) } }
        func release() { lock.lock(); open = true; lock.unlock() }
        var max: Int { lock.lock(); defer { lock.unlock() }; return most }
    }
    let gate = Gate()
    lazy var server: MCPServer = {
        let g = gate
        return MCPServer(version: "1", instructions: "", tools: [
            MCPTool("hold", "Waits for the gate") { _ in g.hold(); return "done" },
            MCPTool("wait", "Waits for the gate", concurrent: 2) { _, _ in g.hold(); return "done" },
            MCPTool("change", "Changes something", changes: true) { _ in g.enter(); usleep(30_000); g.leave(); return "changed" },
        ])
    }()
    func call(_ id: Int, _ tool: String) -> String { #"{"jsonrpc":"2.0","id":\#(id),"method":"tools/call","params":{"name":"\#(tool)","arguments":{}}}"# }
    func waitFor(_ out: Flags, _ s: String, within: TimeInterval = 5) -> Bool {
        let end = Date().addingTimeInterval(within)
        while Date() < end { if out.all.contains(where: { $0.contains(s) }) { return true }; Thread.sleep(forTimeInterval: 0.01) }
        return false
    }

    func testRefusesCallsBeyondTheLimitsAndDuplicateIds() {
        let out = Flags(); server.output { out.add($0) }
        server.receive(call(1, "wait")); server.receive(call(2, "wait"))
        server.receive(call(3, "wait"))
        XCTAssertTrue(waitFor(out, #""id":3"#))
        XCTAssertTrue(out.all.first { $0.contains(#""id":3"#) }!.contains("already running 2 times"))
        server.receive(call(1, "hold"))
        XCTAssertTrue(waitFor(out, "still running"))
        XCTAssertTrue(out.all.first { $0.contains("still running") }!.contains("-32600"))
        for i in 10..<24 { server.receive(call(i, "hold")) }   // 16 in progress now
        server.receive(call(99, "hold"))
        XCTAssertTrue(waitFor(out, #""id":99"#))
        XCTAssertTrue(out.all.first { $0.contains(#""id":99"#) }!.contains("Too many tool calls"))
        gate.release()
        server.drain()
        XCTAssertEqual(out.all.filter { $0.contains(#""text":"done""#) }.count, 16)
        // With the others finished, a new call is taken again.
        server.receive(call(100, "hold")); server.drain()
        XCTAssertTrue(out.all.contains { $0.contains(#""id":100"#) && $0.contains("done") })
    }

    func testChangesRunOneAtATime() {
        let out = Flags(); server.output { out.add($0) }
        for i in 0..<6 { server.receive(call(i, "change")) }
        server.drain()
        XCTAssertEqual(out.all.filter { $0.contains("changed") }.count, 6)
        XCTAssertEqual(gate.max, 1)
    }

    func testACallCancelledWhileItWaitsItsTurnNeverRuns() {
        let out = Flags(); server.output { out.add($0) }
        let g = gate
        let s = MCPServer(version: "1", instructions: "", tools: [
            MCPTool("slow", "Holds the line", changes: true) { _ in g.hold(); return "slow" },
            MCPTool("change", "Changes something", changes: true) { _ in g.enter(); g.leave(); return "changed" },
        ])
        s.output { out.add($0) }
        s.receive(call(1, "slow")); s.receive(call(2, "change"))
        s.receive(#"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":2}}"#)
        g.release(); s.drain()
        XCTAssertEqual(g.max, 0)
        XCTAssertFalse(out.all.contains { $0.contains(#""id":2"#) })
    }
}

final class DevtopToolsTests: XCTestCase {
    // Start and stop links carry a key kept beside Devtop's files: these tests keep theirs apart from the real one.
    private var support = ""
    override func setUp() { support = Paths.support; Paths.support = NSTemporaryDirectory() + "devtoptools-\(UUID().uuidString)" }
    override func tearDown() { try? FileManager.default.removeItem(atPath: Paths.support); Paths.support = support }
    let shop = Stack(root: "/w/shop", parts: [StackPart(name: "web", command: "npm run dev", port: 4100), StackPart(name: "api", folder: "api", command: "php artisan serve", port: 8100)])
    func proc(_ pid: Int32, root: String?, ports: [UInt16]) -> Proc {
        Proc(key: .init(pid: pid, start: 1), ppid: 1, uid: 501, name: "node", label: "Vite dev", cwd: root ?? "/", projectRoot: root,
             listeners: ports.map { Listener(port: $0, address: "127.0.0.1") })
    }
    func env(procs: [Proc]) -> DevtopTools.Env {
        var e = DevtopTools.Env()
        let s = shop
        e.stacks = { [s] }; e.procs = { procs }; e.routes = { [] }; e.registry = { nil }; e.running = { [] }; e.wait = 0.2
        e.ask = { _ in true } // never the real Devtop app on this Mac
        var w = ProblemWatch.Sources(support: NSTemporaryDirectory() + "no-devtop-\(UUID().uuidString)")
        w.stacks = { [s] }; w.running = { [] }; w.logPath = { "/nonexistent/\(($0 as NSString).lastPathComponent)/\($1).log" }
        e.problems = ProblemWatch(w)
        return e
    }

    func testFindsTheProjectByNameOrFolder() throws {
        let e = env(procs: [])
        XCTAssertEqual(try DevtopTools.stack(["project": "Shop"], e).root, "/w/shop")
        XCTAssertEqual(try DevtopTools.stack(["folder": "/w/shop/api/app"], e).root, "/w/shop")
        XCTAssertThrowsError(try DevtopTools.stack(["folder": "/w/other"], e))
        XCTAssertThrowsError(try DevtopTools.parts(shop, ["part": "worker"]))
    }

    func testListsSavedAndUnsavedProjectsWithoutTemporaryPorts() {
        let text = DevtopTools.listProjects(env(procs: [proc(1, root: "/w/shop", ports: [4100]), proc(2, root: "/w/blog", ports: [4005, 52000]), proc(3, root: "/w/quiet", ports: [61000])]))
        XCTAssertTrue(text.contains("shop (running)"))
        XCTAssertTrue(text.contains("web :4100 running"))
        XCTAssertTrue(text.contains("api :8100 not running"))
        XCTAssertTrue(text.contains("blog — /w/blog · :4005"))
        XCTAssertFalse(text.contains("52000"))
        XCTAssertFalse(text.contains("quiet"))
    }

    func testStartAsksTheAppAndWaitsForThePorts() throws {
        var e = env(procs: [proc(1, root: "/w/shop", ports: [4100])])
        let asked = Box()
        e.ask = { asked.urls.append($0); return true }
        XCTAssertEqual(try DevtopTools.control("start", ["project": "shop", "part": "web"], e), "shop · web is running on :4100.")
        // With this Mac's key, so the app doesn't ask the person first.
        XCTAssertEqual(asked.urls.first?.absoluteString, "devtop://start?root=/w/shop&part=web&key=\(LinkKey.current()!)")
        XCTAssertFalse(LinkKey.needsConsent(asked.urls[0]))
        // The api never opens its port: the answer says so.
        XCTAssertTrue(try DevtopTools.control("start", ["project": "shop"], e).contains("hasn't opened :8100"))
    }

    func testFreePortSkipsUsedSavedAndAirPlayPorts() throws {
        let e = env(procs: [proc(1, root: "/w/x", ports: [4999])])
        XCTAssertEqual(try DevtopTools.freePort(["from": 4999], e), "5001")
        XCTAssertEqual(try DevtopTools.freePort(["from": 4100], e), "4101")   // 4100 is saved for shop
        XCTAssertEqual(try DevtopTools.freePort(["kind": "backend"], e), "8101")
    }

    func testFreePortFollowsTheRegistrysNextFreeAndNeverGoesLow() throws {
        var e = env(procs: [])
        let md = "Next free: Scout FE **3014** · Scout BE **8014** · other FE **4023** · other BE **8140**.\n\n| Port | Project |\n|---|---|\n| 8102 | x |\n"
        e.registry = { PortRegistry(markdown: md) }
        XCTAssertTrue(try DevtopTools.freePort([:], e).hasPrefix("4023 "))
        XCTAssertTrue(try DevtopTools.freePort(["kind": "backend"], e).hasPrefix("8140 "))
        XCTAssertTrue(try DevtopTools.freePort(["from": 8100], e).hasPrefix("8101 "))   // an explicit start wins
        XCTAssertEqual(Int(try DevtopTools.freePort(["from": 0], env(procs: [])))!, 1024)
    }

    /// A restart right after a stop needs the old process gone, not only its port closed.
    func testStopWaitsUntilTheProcessesHaveExited() throws {
        var e = env(procs: [])
        let left = Box()
        left.count = 3
        let gone = StackRunner.Started(root: "/w/shop", part: "web", pid: 1, start: 1, log: "")
        e.running = { left.count -= 1; return left.count > 0 ? [gone] : [] }
        e.wait = 5
        XCTAssertEqual(try DevtopTools.control("stop", ["project": "shop", "part": "web"], e), "shop · web stopped.")
        XCTAssertEqual(left.count, 0)
    }

    func testStopPortLeavesThingsOutsideProjectsAlone() {
        XCTAssertThrowsError(try DevtopTools.stopPort(5432, env(procs: [proc(9, root: nil, ports: [5432])]))) {
            XCTAssertTrue($0.localizedDescription.contains("isn't in a project folder"))
        }
    }

    func testMailComesWithItsLinks() throws {
        let dir = NSTemporaryDirectory() + "mail-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let raw = "From: Shop <a@shop.test>\r\nTo: ana@example.com\r\nSubject: Reset your password\r\nContent-Type: text/html\r\n\r\n<p>Hi</p><a href=\"https://shop.test/reset?token=abc&amp;email=ana\">Reset</a>\r\n"
        try raw.write(toFile: dir + "/1.eml", atomically: true, encoding: .utf8)
        var e = env(procs: []); e.mail = dir
        let text = DevtopTools.readMail(["to": "ana"], e)
        XCTAssertTrue(text.contains("Subject: Reset your password"))
        XCTAssertTrue(text.contains("https://shop.test/reset?token=abc&email=ana"))
        XCTAssertTrue(DevtopTools.readMail(["to": "bob"], e).hasPrefix("No mail to bob"))
    }
}

final class Box: @unchecked Sendable { var urls: [URL] = []; var count = 0 }

final class AssistantLinkTests: XCTestCase {
    var home = ""
    override func setUp() { home = NSTemporaryDirectory() + "home-\(UUID().uuidString)"; try? FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true) }
    func app(_ id: String) -> AssistantApp { AssistantApp.all.first { $0.id == id }! }
    let bin = "/Applications/Devtop.app/Contents/Helpers/devtop"

    func testJSONKeepsTheOtherServers() throws {
        let cursor = app("cursor"), path = cursor.path(home: home)
        XCTAssertEqual(AssistantLink.state(cursor, binary: bin, home: home), .notInstalled)
        try FileManager.default.createDirectory(atPath: home + "/.cursor", withIntermediateDirectories: true)
        try #"{"mcpServers":{"db":{"command":"db-mcp"}},"theme":"dark"}"#.write(toFile: path, atomically: true, encoding: .utf8)
        XCTAssertEqual(AssistantLink.state(cursor, binary: bin, home: home), .available)
        try AssistantLink.connect(cursor, binary: bin, home: home)
        XCTAssertEqual(AssistantLink.state(cursor, binary: bin, home: home), .connected)
        let o = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: path))) as! [String: Any]
        XCTAssertEqual(o["theme"] as? String, "dark")
        XCTAssertNotNil((o["mcpServers"] as? [String: Any])?["db"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: path + ".before-devtop"))
        XCTAssertEqual(AssistantLink.state(cursor, binary: "/elsewhere/devtop", home: home), .elsewhere(bin))
        try AssistantLink.disconnect(cursor, home: home)
        XCTAssertEqual(AssistantLink.state(cursor, binary: bin, home: home), .available)
        XCTAssertNotNil(((try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: path))) as! [String: Any])["mcpServers"] as? [String: Any])?["db"])
    }

    /// The Claude Code plugin in plugins/devtop carries the same skill the app installs, and the app's version.
    func testClaudeCodePluginMatchesTheApp() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let skill = try String(contentsOf: root.appendingPathComponent("plugins/devtop/skills/devtop/SKILL.md"), encoding: .utf8)
        let expected = DevtopSkill.text.replacingOccurrences(of: DevtopSkill.mark + "\n", with: "") + "\n"
        XCTAssertEqual(skill, expected, "plugins/devtop/skills/devtop/SKILL.md differs from DevtopSkill.text: copy it over, without the mark line")
        let manifest = try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("plugins/devtop/.claude-plugin/plugin.json"))) as! [String: Any]
        let version = try String(contentsOf: root.appendingPathComponent("VERSION"), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertEqual(manifest["version"] as? String, version, "plugins/devtop/.claude-plugin/plugin.json version should match VERSION")
    }

    func testCodexGetsTheSkillAndYourOwnSkillIsKept() throws {
        let codex = app("codex"), skill = home + "/.codex/skills/devtop/SKILL.md"
        try FileManager.default.createDirectory(atPath: home + "/.codex", withIntermediateDirectories: true)
        try AssistantLink.connect(codex, binary: bin, home: home)
        XCTAssertEqual(try String(contentsOfFile: skill, encoding: .utf8), DevtopSkill.text)
        // An older copy is brought up to date; disconnecting takes it out, folder and all.
        try "old \(DevtopSkill.mark)".write(toFile: skill, atomically: true, encoding: .utf8)
        DevtopSkill.refresh(home: home)
        XCTAssertEqual(try String(contentsOfFile: skill, encoding: .utf8), DevtopSkill.text)
        try AssistantLink.disconnect(codex, home: home)
        XCTAssertFalse(FileManager.default.fileExists(atPath: home + "/.codex/skills/devtop"))
        // A devtop skill the developer wrote is never replaced or removed.
        let mine = home + "/.claude/skills/devtop/SKILL.md"
        try FileManager.default.createDirectory(atPath: home + "/.claude/skills/devtop", withIntermediateDirectories: true)
        try "---\nname: devtop\n---\nmine".write(toFile: mine, atomically: true, encoding: .utf8)
        XCTAssertEqual(DevtopSkill.install("claude-code", home: home), .keptOwn)
        DevtopSkill.refresh(home: home)
        XCTAssertEqual(DevtopSkill.remove("claude-code", home: home), .keptOwn)
        XCTAssertEqual(try String(contentsOfFile: mine, encoding: .utf8), "---\nname: devtop\n---\nmine")
        XCTAssertEqual(DevtopSkill.install("cursor", home: home), .absent)
    }

    /// The skill names only tools Devtop serves, and nothing of anyone's own setup.
    func testTheSkillNamesRealToolsOnly() {
        let names = Set(DevtopTools.all(DevtopTools.Env()).map(\.name))
        let t = DevtopSkill.text as NSString
        let re = try! NSRegularExpression(pattern: "`([a-z]+_[a-z_]+)`")
        let named = Set(re.matches(in: DevtopSkill.text, range: NSRange(location: 0, length: t.length)).map { t.substring(with: $0.range(at: 1)) })
        XCTAssertFalse(named.isEmpty)
        XCTAssertEqual(named.subtracting(names), Set<String>(), "the skill names tools Devtop doesn't have")
        XCTAssertTrue(DevtopSkill.text.hasPrefix("---\nname: devtop\ndescription: "))
        XCTAssertTrue(DevtopSkill.text.contains(DevtopSkill.mark))
    }

    /// Every tool has a title and honest hints, and every argument says what it is: agents pick and fill tools from these.
    func testEveryToolHasATitleHintsAndDescribedArguments() {
        let tools = DevtopTools.all(DevtopTools.Env())
        let titles = tools.compactMap { ToolHints.of($0.name)?.title }
        XCTAssertEqual(Set(tools.map(\.name)).subtracting(tools.filter { ToolHints.of($0.name) != nil }.map(\.name)), [], "tools without hints")
        XCTAssertEqual(Set(titles).count, titles.count, "two tools share a title")
        XCTAssertEqual(Set(ToolHints.table.keys).subtracting(tools.map(\.name)), [], "hints for tools Devtop doesn't have")
        for t in tools {
            let a = ToolHints.of(t.name)!.annotations(changes: t.changes)
            // Tools that change nothing stay read only. run_tests runs the project's own code, which may write.
            if !t.changes, t.name != "run_tests" { XCTAssertEqual(a["readOnlyHint"] as? Bool, true, t.name) }
            for (key, p) in (t.schema["properties"] as? [String: [String: any Sendable]]) ?? [:] {
                XCTAssertFalse((p["description"] as? String ?? "").isEmpty, "\(t.name).\(key) has no description")
            }
        }
        XCTAssertEqual(ToolHints.of("ci_status")!.annotations(changes: false)["openWorldHint"] as? Bool, true)
        XCTAssertEqual(ToolHints.of("start_project")!.annotations(changes: true)["destructiveHint"] as? Bool, false)
    }

    func testVSCodeEntriesAreTyped() throws {
        let code = app("vscode")
        try AssistantLink.connect(code, binary: bin, home: home)
        let o = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: code.path(home: home)))) as! [String: Any]
        XCTAssertEqual(((o["servers"] as? [String: Any])?["devtop"] as? [String: Any])?["type"] as? String, "stdio")
    }

    func testFilesWithCommentsAreLeftAlone() throws {
        let gemini = app("gemini"), path = gemini.path(home: home)
        try FileManager.default.createDirectory(atPath: home + "/.gemini", withIntermediateDirectories: true)
        try "{ // mine\n }".write(toFile: path, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try AssistantLink.connect(gemini, binary: bin, home: home))
        XCTAssertEqual(try String(contentsOfFile: path, encoding: .utf8), "{ // mine\n }")
    }

    func testTOMLAddsAndRemovesOnlyItsOwnTables() throws {
        let codex = app("codex"), path = codex.path(home: home)
        try FileManager.default.createDirectory(atPath: home + "/.codex", withIntermediateDirectories: true)
        let before = "model = \"x\"\n\n[mcp_servers.other]\ncommand = \"o\"\n\n[desktop]\nfoo = 1\n"
        try before.write(toFile: path, atomically: true, encoding: .utf8)
        try AssistantLink.connect(codex, binary: bin, home: home)
        try AssistantLink.connect(codex, binary: bin, home: home) // twice: still one table
        let text = try String(contentsOfFile: path, encoding: .utf8)
        XCTAssertEqual(text.components(separatedBy: "[mcp_servers.devtop]").count, 2)
        XCTAssertEqual(AssistantLink.state(codex, binary: bin, home: home), .connected)
        try AssistantLink.disconnect(codex, home: home)
        let after = try String(contentsOfFile: path, encoding: .utf8)
        XCTAssertFalse(after.contains("devtop"))
        XCTAssertTrue(after.contains("[mcp_servers.other]") && after.contains("[desktop]\nfoo = 1"))
    }

    func testClaudeCodeUsesItsOwnCommand() throws {
        let cc = app("claude-code")
        try FileManager.default.createDirectory(atPath: home + "/.local/bin", withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: home + "/.local/bin/claude", contents: Data("#!/bin/sh\n".utf8), attributes: [.posixPermissions: 0o755])
        var calls: [[String]] = []
        try AssistantLink.connect(cc, binary: bin, home: home) { _, a in calls.append(a); return (0, "") }
        XCTAssertEqual(calls, [["mcp", "add", "--scope", "user", "devtop", "--", bin, "mcp"]])
    }
}

final class MCPStaleCheckTests: XCTestCase {
    func testNoticesTheProgramWasReplaced() throws {
        let dir = NSTemporaryDirectory() + "stale-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let exe = dir + "/devtop"
        FileManager.default.createFile(atPath: exe, contents: Data("old".utf8))
        let check = MCPStaleCheck(executable: exe)
        XCTAssertNil(check.note())
        // A reinstall removes the app and copies a new one in: a new file at the same path.
        try FileManager.default.removeItem(atPath: exe)
        FileManager.default.createFile(atPath: exe, contents: Data("new".utf8))
        XCTAssertNotNil(check.note())
        XCTAssertTrue(check.note()!.contains("Reconnect"))
    }
}

/// After an update the server swaps itself for the new program on the same connection.
final class MCPReloadTests: XCTestCase {
    var dir = "", exe = ""
    override func setUp() {
        dir = NSTemporaryDirectory() + "reload-\(UUID().uuidString)"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        exe = dir + "/devtop"
        FileManager.default.createFile(atPath: exe, contents: Data("old".utf8))
    }
    override func tearDown() { try? FileManager.default.removeItem(atPath: dir) }

    final class Execs: @unchecked Sendable {
        let lock = NSLock(); var calls: [(String, [String], MCPHandoff)] = []; var succeed = true
        func add(_ c: (String, [String], MCPHandoff)) { lock.lock(); calls.append(c); lock.unlock() }
    }
    func server(_ execs: Execs, tools: [MCPTool] = []) -> MCPServer {
        var s = MCPServer(version: "1", instructions: "", tools: tools + [MCPTool("echo", "Says it back", properties: ["text": ["type": "string"]]) { a in a.string("text") ?? "" }])
        s.footer = { "Reconnect, please." }
        var r = MCPReload(check: MCPStaleCheck(executable: exe), arguments: ["/x/devtop", "mcp"])
        r.settle = 0
        r.extras = { ["problems": "where it got to"] }
        r.exec = { path, args, h in execs.add((path, args, h)); return execs.succeed }
        s.reload = r
        return s
    }
    func replace() {
        try? FileManager.default.removeItem(atPath: exe)
        FileManager.default.createFile(atPath: exe, contents: Data("new".utf8))
    }

    func testHandoffSurvivesTheEnvironment() throws {
        let h = MCPHandoff(protocolVersion: "2025-06-18", initialized: true, subscribed: ["devtop://projects/bakery/problems"],
                           pending: Data("{\"id\":1}\n{\"id\":".utf8), version: "12-34", extras: ["problems": "x"])
        XCTAssertEqual(MCPHandoff.decode(h.encoded()), h)
        XCTAssertNil(MCPHandoff.decode("not base64 json"))
        setenv(MCPHandoff.variable, h.encoded(), 1)
        XCTAssertEqual(MCPHandoff.take(), h)
        XCTAssertNil(getenv(MCPHandoff.variable), "taken out, so nothing it starts inherits it")
    }

    func testReaderKnowsWhatItReadPastTheLine() throws {
        var fds: [Int32] = [0, 0]; XCTAssertEqual(pipe(&fds), 0)
        let text = "first\r\nsecond\nthi"
        _ = text.withCString { write(fds[1], $0, strlen($0)) }
        let r = MCPLineReader(fd: fds[0])
        XCTAssertEqual(r.next().map { String(decoding: $0, as: UTF8.self) }, "first")
        XCTAssertEqual(String(decoding: r.buffered, as: UTF8.self), "second\nthi", "read ahead, not lost")
        close(fds[1])
        XCTAssertEqual(r.next().map { String(decoding: $0, as: UTF8.self) }, "second")
        XCTAssertEqual(r.next().map { String(decoding: $0, as: UTF8.self) }, "thi")
        XCTAssertNil(r.next())
        close(fds[0])
    }

    func testSaysToolsCanChange() throws {
        let r = server(Execs()).handle(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}"#)!
        XCTAssertTrue(r.contains(#""tools":{"listChanged":true}"#), r)
    }

    func testHandsOverToTheNewProgramOncePerVersion() throws {
        let execs = Execs(), s = server(execs)
        _ = s.handle(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}"#)
        _ = s.handle(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)
        let line = Data(#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#.utf8), rest = Data(#"{"jsonrpc":"2.0","id":3,"meth"#.utf8)
        XCTAssertFalse(s.reloadIfReplaced(line: line, rest: rest), "nothing changed yet")
        XCTAssertNil(s.note(), "the note waits until switching has failed")
        replace()
        XCTAssertTrue(s.reloadIfReplaced(line: line, rest: rest))
        XCTAssertEqual(execs.calls.count, 1)
        let (path, args, h) = execs.calls[0]
        XCTAssertEqual(path, URL(fileURLWithPath: exe).resolvingSymlinksInPath().path)
        XCTAssertEqual(args, ["/x/devtop", "mcp"])
        XCTAssertEqual(h.protocolVersion, "2025-06-18")
        XCTAssertTrue(h.initialized)
        XCTAssertEqual(h.extras["problems"], "where it got to")
        XCTAssertEqual(String(decoding: h.pending, as: UTF8.self), #"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"# + "\n" + #"{"jsonrpc":"2.0","id":3,"meth"#)
        // Never twice for the same version of the program.
        XCTAssertFalse(s.reloadIfReplaced(line: line, rest: Data()))
        XCTAssertEqual(execs.calls.count, 1)
    }

    func testWaitsWhileACallIsRunning() throws {
        let execs = Execs(), gate = DispatchSemaphore(value: 0)
        let s = server(execs, tools: [MCPTool("slow", "Waits") { _ in gate.wait(); return "done" }])
        let out = Flags(); s.output { out.add($0) }
        replace()
        s.receive(#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"slow","arguments":{}}}"#)
        XCTAssertFalse(s.reloadIfReplaced(line: Data("{}".utf8), rest: Data()))
        XCTAssertTrue(execs.calls.isEmpty, "a call in flight would be cut off")
        gate.signal(); s.drain()
        XCTAssertTrue(s.reloadIfReplaced(line: Data("{}".utf8), rest: Data()))
        XCTAssertEqual(execs.calls.count, 1)
    }

    func testSwitchesWhileNothingIsAsked() throws {
        let execs = Execs(), s = server(execs)
        _ = s.handle(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}"#)
        _ = s.handle(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)
        XCTAssertFalse(s.reloadWhileIdle(), "nothing changed yet")
        replace()
        XCTAssertTrue(s.reloadWhileIdle())
        XCTAssertEqual(execs.calls[0].2.pending, Data(), "only the connection is handed over")
        // The new program says so at once, without being asked anything.
        let next = server(Execs()), out = Flags(); next.output { out.add($0) }
        next.resume(execs.calls[0].2)
        XCTAssertEqual(out.all, [#"{"jsonrpc":"2.0","method":"notifications/tools/list_changed"}"#])
    }

    func testAProgramStillBeingCopiedIsTriedAgain() throws {
        let execs = Execs(), tries = Flags()
        var s = server(execs)
        s.reload?.probe = { _ in tries.add("try"); return tries.all.count > 2 }
        replace()
        XCTAssertFalse(s.reloadWhileIdle()); XCTAssertFalse(s.reloadWhileIdle())
        XCTAssertTrue(s.reloadWhileIdle(), "whole by now")
        XCTAssertEqual(execs.calls.count, 1)
    }

    func testWhenSwitchingFailsTheNoteComesBack() throws {
        let execs = Execs(); execs.succeed = false
        let s = server(execs)
        replace()
        XCTAssertFalse(s.reloadIfReplaced(line: Data("{}".utf8), rest: Data()))
        XCTAssertEqual(s.note(), "Reconnect, please.")
        let r = s.handle(#"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"echo","arguments":{"text":"hi"}}}"#)!
        XCTAssertTrue(r.contains("Reconnect, please."), r)
        XCTAssertFalse(s.reloadIfReplaced(line: Data("{}".utf8), rest: Data()), "not tried again for the same version")
        XCTAssertEqual(execs.calls.count, 1)
    }

    func testAProgramThatDoesntRunIsNotSwitchedTo() throws {
        let execs = Execs()
        var s = server(execs)
        s.reload?.probe = { MCPReload.runs($0, []) } // a text file, not a program
        replace()
        XCTAssertFalse(s.reloadIfReplaced(line: Data("{}".utf8), rest: Data()))
        XCTAssertTrue(execs.calls.isEmpty)
        XCTAssertEqual(s.note(), "Reconnect, please.")
        XCTAssertTrue(MCPReload.runs("/usr/bin/true", []))
        XCTAssertFalse(MCPReload.runs("/usr/bin/false", []))
    }

    /// The new program answers what the old one had read, then tells the app to fetch the tools again.
    func testTheNewServerAnswersThePendingRequestThenSaysToolsChanged() throws {
        for first in [#"{"jsonrpc":"2.0","id":7,"method":"tools/list"}"#, #"{"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":"echo","arguments":{"text":"hi"}}}"#] {
            let s = server(Execs())
            let out = Flags(); s.output { out.add($0) }
            let h = MCPHandoff(protocolVersion: "2025-06-18", initialized: true, pending: Data((first + "\n" + #"{"jsonrpc":"2.0","id":8,"method":"ping"}"#).utf8))
            s.resume(h)
            // The app stays connected until it has its answers: closing first would cancel calls that hadn't started.
            var fds: [Int32] = [0, 0]; XCTAssertEqual(pipe(&fds), 0)
            let done = expectation(description: "run ends"), input = fds[0]
            DispatchQueue.global().async { s.run(input: input); done.fulfill() }
            let end = Date().addingTimeInterval(10)
            // (The last line read ahead has no line end, so it is only taken in when the input closes.)
            while Date() < end, !(out.all.contains { $0.contains(#""id":7"#) } && out.all.contains { $0.contains("list_changed") }) {
                Thread.sleep(forTimeInterval: 0.02)
            }
            close(fds[1]); wait(for: [done], timeout: 10); close(fds[0])
            let lines = out.all
            let answered = try XCTUnwrap(lines.firstIndex { $0.contains(#""id":7"#) }, "\(lines)")
            let changed = try XCTUnwrap(lines.firstIndex { $0.contains("notifications/tools/list_changed") }, "\(lines)")
            XCTAssertLessThan(answered, changed)
            XCTAssertTrue(lines.contains { $0.contains(#""id":8"#) }, "the rest read ahead is handled too")
            XCTAssertEqual(lines.filter { $0.contains("list_changed") }.count, 1)
        }
    }

    func testAnAppThatHadntInitializedHearsNothingExtra() {
        let s = server(Execs())
        let out = Flags(); s.output { out.add($0) }
        s.resume(MCPHandoff(protocolVersion: nil, initialized: false))
        XCTAssertTrue(out.all.isEmpty)
    }
}
