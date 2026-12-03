import XCTest
@testable import Engine

final class FeatureTests: XCTestCase {
    func tmp() -> String {
        let d = NSTemporaryDirectory() + "amp-\(UUID().uuidString.prefix(8))"
        try! FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(atPath: d) }
        return d
    }

    func testGit() throws {
        XCTAssertNil(Git.info(tmp()), "not a repository")
        let d = tmp()
        // Setup gets a long timeout: the first git run on a fresh CI runner can take several seconds.
        XCTAssertNotNil(Git.run(["-C", d, "init", "-q", "-b", "trunk"], timeout: 60))
        XCTAssertNotNil(Git.run(["-C", d, "remote", "add", "origin", "git@github.com:me/app.git"], timeout: 60))
        try "x".write(toFile: d + "/a.txt", atomically: true, encoding: .utf8)
        let g = try XCTUnwrap(Git.info(d))
        XCTAssertEqual(g.branch, "trunk"); XCTAssertEqual(g.untracked, 1); XCTAssertTrue(g.dirty)
        XCTAssertEqual(g.remote?.absoluteString, "https://github.com/me/app")
        XCTAssertEqual(Git.web("https://user:token@gitlab.com/a/b.git")?.absoluteString, "https://gitlab.com/a/b", "credentials must be dropped")
        XCTAssertNil(Git.web("/local/path"))
        XCTAssertEqual(Git.parse("# branch.head main\n# branch.ab +2 -1\n1 .M N... x\n? y\n").summary, "main · 2 changed · ↑2 ↓1".replacingOccurrences(of: "↑2 ↓1", with: "↑2 · ↓1"))
    }

    func testHistory() throws {
        let path = tmp() + "/h/history.sqlite", h = try XCTUnwrap(History(path: path)), now = Date()
        for m in 0..<10 { for k in 0..<3 { h.add(["/p/a": (Double(m) + Double(k), 100), "": (50, 200)], at: now.addingTimeInterval(Double(m - 10) * 60 + Double(k))) } }
        h.flush()
        let pts = h.points("/p/a", since: now.addingTimeInterval(-3600))
        XCTAssertGreaterThanOrEqual(pts.count, 9); XCTAssertEqual(pts.first!.memory, 100)
        let t = h.totals(since: now.addingTimeInterval(-3600))
        XCTAssertEqual(t.map(\.project), ["/p/a"], "the whole-Mac row is not a project")
        XCTAssertEqual(h.points("'; DROP TABLE samples;--", since: .distantPast.addingTimeInterval(1e9)).count, 0)
        let perm = try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int
        XCTAssertEqual(perm, 0o600)
        XCTAssertFalse(try XCTUnwrap(History(path: path)).totals(since: now.addingTimeInterval(-3600)).isEmpty, "survives reopening")
        h.clear(); XCTAssertTrue(h.totals(since: .init(timeIntervalSince1970: 0)).isEmpty)
        XCTAssertNil(History(path: "/nonexistent/x/y.sqlite"))
    }

    func testProjectFinderNoticesNewRepository() throws {
        let d = NSHomeDirectory() + "/.amp-test-\(UUID().uuidString.prefix(6))"
        try FileManager.default.createDirectory(atPath: d + "/sub", withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: d) }
        var f = ProjectFinder()
        XCTAssertNil(f.root(for: d + "/sub"))
        try FileManager.default.createDirectory(atPath: d + "/.git", withIntermediateDirectories: true)
        sleep(9); f.reset()
        XCTAssertEqual(f.root(for: d + "/sub"), d)
    }

    func testAgents() {
        func p(_ pid: Int32, _ pp: Int32, _ name: String, _ cmd: String, cpu: Double = 1, path: String = "/usr/bin/x") -> Proc {
            Proc(key: .init(pid: pid, start: 1), ppid: pp, uid: 501, name: name, label: name, command: cmd, path: path, cpu: cpu, memory: 10)
        }
        let a = AgentSession.all([p(1, 0, "launchd", ""), p(5, 1, "2.1.3", "claude --x"), p(6, 5, "zsh", "zsh"), p(7, 6, "node", "node vite", cpu: 9), p(8, 5, "claude", "claude helper"),
                                  p(9, 1, "node", "node /opt/bin/codex"), p(10, 1, "Claude", "Claude", path: "/Applications/Claude.app/Contents/MacOS/Claude"), p(11, 1, "node", "node server.js")])
        XCTAssertEqual(a.map(\.proc.pid), [5, 9]); XCTAssertEqual(a.map(\.tool), ["Claude Code", "Codex"])
        XCTAssertEqual(a[0].children.count, 3); XCTAssertEqual(a[0].memory, 40); XCTAssertTrue(a[0].working); XCTAssertFalse(a[1].working)
        XCTAssertNil(a[0].project, "started from no project and runs nothing in one")
    }

    func testAgentStartedOutsideAProjectTakesItsProcessesProject() {
        func p(_ pid: Int32, _ pp: Int32, _ name: String, root: String? = nil) -> Proc {
            Proc(key: .init(pid: pid, start: 1), ppid: pp, uid: 501, name: name, label: name, command: name, path: "/usr/bin/x", projectRoot: root, cpu: 0, memory: 10)
        }
        let a = AgentSession.all([p(5, 1, "claude"), p(6, 5, "node", root: "/u/code/shop"), p(7, 5, "php", root: "/u/code/shop"), p(8, 5, "node", root: "/u/code/blog")])
        XCTAssertEqual(a.first?.project, "shop"); XCTAssertEqual(a.first?.projectRoot, "/u/code/shop")
        let t = AgentTracker(); t.update(a)
        XCTAssertEqual(t.records.first?.project, "shop")
    }

    func testAgentHelpersAreNotSessionsAndAFolderNamesASession() {
        func p(_ pid: Int32, _ pp: Int32, _ command: String, cwd: String) -> Proc {
            Proc(key: .init(pid: pid, start: 1), ppid: pp, uid: 501, name: "claude", label: "claude", command: command, path: "/u/.local/bin/claude", cwd: cwd, cpu: 0, memory: 10)
        }
        let home = NSHomeDirectory()
        let a = AgentSession.all([p(5, 1, "claude --chrome-native-host", cwd: home + "/.claude/chrome"), p(6, 1, "claude mcp serve", cwd: home),
                                  p(7, 1, "claude --dangerously-skip-permissions", cwd: home + "/dev/notes"), p(8, 1, "claude", cwd: home)])
        XCTAssertEqual(a.map(\.proc.pid), [7, 8])
        XCTAssertEqual(a.first?.project, "notes")
        XCTAssertNil(a.last?.project, "the home folder names nothing")
        for c in ["/", "/private/tmp/x", home + "/.claude/chrome", home + "/Library/Caches"] { XCTAssertNil(AgentSession.workFolder(c), c) }
        let r = AgentRecord(pid: 1, start: 1, tool: "Claude Code", folder: home + "/dev/notes", project: nil)
        XCTAssertEqual(r.name, "notes")
    }

    func testStorage() throws {
        let d = tmp()
        try FileManager.default.createDirectory(atPath: d + "/dev/app/node_modules", withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: d + "/dev/app/vendor", withIntermediateDirectories: true)
        try Data(repeating: 1, count: 60 << 20).write(to: URL(fileURLWithPath: d + "/dev/app/node_modules/big"))
        try Data(repeating: 1, count: 60 << 20).write(to: URL(fileURLWithPath: d + "/dev/app/vendor/src"))
        symlink("/", d + "/dev/app/loop")
        var items: [StorageItem] = []
        Storage.scan(home: d, projects: d + "/dev", cancelled: { false }) { items.append($0) }
        XCTAssertEqual(items.map(\.name), ["app › node_modules"], "vendor without composer.json is source")
        XCTAssertGreaterThanOrEqual(items[0].bytes, 60 << 20)
        items = []; Storage.scan(home: d, projects: d + "/dev", cancelled: { true }) { items.append($0) }
        XCTAssertTrue(items.isEmpty)
    }

    func testDiskRates() throws {
        let s = Sampler(); _ = s.sample()
        let f = tmp() + "/w", fd = open(f, O_CREAT | O_RDWR, 0o600); defer { close(fd) }
        let b = [UInt8](repeating: 7, count: 8 << 20); write(fd, b, b.count); _ = fcntl(fd, F_FULLFSYNC)
        usleep(200_000)
        XCTAssertGreaterThan(try XCTUnwrap(s.sample().procs.first { $0.pid == getpid() }?.diskWrite), 1_048_576)
    }

    func testDockerParsing() throws {
        XCTAssertEqual(DockerClient.dechunk(Data("4\r\nWiki\r\n5\r\npedia\r\n0\r\n\r\n".utf8)), Data("Wikipedia".utf8))
        XCTAssertEqual(DockerClient.demux(Data([1, 0, 0, 0, 0, 0, 0, 2, 104, 105])), "hi")
        XCTAssertEqual(DockerClient.demux(Data("plain tty".utf8)), "plain tty")
        XCTAssertEqual(DockerClient.demux(Data([1, 0, 0, 0, 255, 0, 0, 0, 104])), "h", "truncated frame")
        XCTAssertThrowsError(try DockerClient.parse(Data("HTTP/1.1 409 Conflict\r\n\r\n{\"message\":\"busy\"}".utf8))) { XCTAssertEqual($0 as? DockerClient.Failure, .http(409, "busy")) }
        XCTAssertThrowsError(try DockerClient(paths: ["/nope.sock"]).containers()) { XCTAssertEqual($0 as? DockerClient.Failure, .unavailable) }
    }

    /// A stand-in Docker engine on a real unix socket.
    func testDockerOverSocket() throws {
        let path = "/tmp/amp-\(UUID().uuidString.prefix(8)).sock", srv = socket(AF_UNIX, SOCK_STREAM, 0)
        var a = sockaddr_un(); a.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &a.sun_path) { $0.copyBytes(from: Array(path.utf8)) }
        XCTAssertEqual(withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(srv, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }, 0)
        listen(srv, 16)
        defer { close(srv); unlink(path) }
        let lock = NSLock(); var seen: [String] = [], tick = 0.0
        Thread.detachNewThread {
            while true {
                let c = accept(srv, nil, nil); if c < 0 { return }
                var b = [UInt8](repeating: 0, count: 4096); let n = recv(c, &b, b.count, 0)
                let line = String(decoding: b[0..<max(0, n)], as: UTF8.self).components(separatedBy: "\r\n")[0]
                lock.lock(); seen.append(line); tick += 1; let t = tick; lock.unlock()
                var body = "", code = "200 OK"
                if line.contains("/containers/json") {
                    body = #"[{"Id":"abc","Names":["/web"],"Image":"nginx","State":"running","Status":"Up","Labels":{"com.docker.compose.project":"shop"},"Ports":[{"PublicPort":8080},{"PublicPort":8080},{"PrivatePort":1}]},{"Id":"def","Names":["/old"],"Image":"redis","State":"exited","Status":"Exited","Labels":null,"Ports":[]}]"#
                } else if line.contains("/stats") {
                    body = "{\"cpu_stats\":{\"cpu_usage\":{\"total_usage\":\(t * 100)},\"system_cpu_usage\":\(t * 1000),\"online_cpus\":4},\"memory_stats\":{\"usage\":1000,\"stats\":{\"inactive_file\":400}}}"
                } else if line.contains("/stop") { code = "204 No Content" } else { code = "404 Not Found"; body = "{\"message\":\"no\"}" }
                let r = Array("HTTP/1.1 \(code)\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)".utf8); send(c, r, r.count, 0); close(c)
            }
        }
        let d = DockerClient(paths: ["/nope.sock", path])
        var c = try d.containers()
        XCTAssertEqual(c.map(\.name), ["web", "old"]); XCTAssertEqual(c[0].ports, [8080]); XCTAssertEqual(c[0].memory, 600); XCTAssertNil(c[0].cpu); XCTAssertEqual(c[0].compose, "shop")
        c = try d.containers()
        XCTAssertEqual(try XCTUnwrap(c[0].cpu), 40, accuracy: 0.01)
        XCTAssertNoThrow(try d.perform(.stop, "abc"))
        XCTAssertThrowsError(try d.logs("abc"))
        XCTAssertTrue(seen.contains { $0.hasPrefix("POST /containers/abc/stop") })
    }

    func testQueryKinds() {
        let p = Proc(key: .init(pid: 5, start: 1), ppid: 1, uid: getuid(), name: "node", label: "Vite", command: "node vite", projectRoot: "/w/a", listeners: [.init(port: 3000, address: "*")])
        for q in ["is:server", "is:exposed", "is:orphan", "is:mine", "is:"] { XCTAssertTrue(Query(q).matches(p), q) }
        for q in ["is:agent", "is:zombie"] { XCTAssertFalse(Query(q).matches(p), q) }
    }

    func testOriginURLFromConfig() {
        let c = """
        [core]
        \tbare = false
        [remote "upstream"]
        \turl = git@github.com:other/x.git
        [remote "origin"]
        \turl = git@github.com:me/app.git
        \tfetch = +refs/heads/*:refs/remotes/origin/*
        """
        XCTAssertEqual(Git.originURL(config: c), "git@github.com:me/app.git")
        XCTAssertNil(Git.originURL(config: "[core]\n\tbare = false"))
    }
}
