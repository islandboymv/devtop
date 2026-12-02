import XCTest
@testable import Engine

final class DevToolsTests: XCTestCase {
    func tmp() -> String {
        let d = NSTemporaryDirectory() + "amp-\(UUID().uuidString.prefix(8))"
        try! FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(atPath: d) }
        return d
    }
    func proc(_ pid: Int32, _ name: String, ppid: Int32 = 1, command: String? = nil, cwd: String = "", root: String? = nil, cpu: Double? = 0,
              memory: UInt64? = 10 << 20, ports: [UInt16] = [], start: UInt64 = 1) -> Proc {
        Proc(key: ProcKey(pid: pid, start: start), ppid: ppid, uid: 501, name: name, label: name, command: command ?? name, path: "/usr/bin/" + name,
             cwd: cwd, projectRoot: root, cpu: cpu, memory: memory, listeners: ports.map { Listener(port: $0, address: "127.0.0.1") })
    }

    static let registryText = """
    # Local dev port registry — `~/dev`

    Next free: Team FE **3012** · other BE **8133**.

    ## Ranges

    | Range | Use |
    |---|---|
    | 3000–3099 | Team frontends |
    | 4000–4099 | Everything else |
    | 33xx / 54xx | Docker databases |

    ## Apps — frontend ports FROZEN by OAuth redirect URIs

    | Project | Frontend | Backend | OAuth client id |
    |---|---|---|---|
    | Storefront (`shop-web`) | 3000 | 8000 | `abc` |

    ## Everything else

    | Port | Project | Service |
    |---|---|---|
    | 4000 | acme | frontend |
    | 8100 | acme | api (uvicorn) |
    | 4001 | gone-project | web |
    | 4002 | acme | admin |
    | 4002 | other | web |
    """

    func testRegistryKeepsServicesGroupsAndRanges() {
        let r = PortRegistry(markdown: Self.registryText, home: "/Users/x")
        XCTAssertEqual(r.ranges.map(\.ports), [3000...3099, 4000...4099], "33xx is not a range")
        XCTAssertEqual(r.nextFree(r.ranges[1]), 4003)
        XCTAssertEqual(r.declaredNext.map(\.port), [3012, 8133]); XCTAssertEqual(r.declaredNext.first?.label, "Team FE")
        let shop = r.ports(for: "shop-web")
        XCTAssertEqual(shop.map(\.port), [3000, 8000])
        XCTAssertEqual(shop.first?.service, "frontend"); XCTAssertTrue(shop.first!.group.contains("OAuth"))
        XCTAssertEqual(r.ports(for: "acme").first { $0.port == 8100 }?.service, "api (uvicorn)")
    }

    func testRegistryCheck() throws {
        let scope = tmp()
        for f in ["acme", "shop-web", "other"] { try FileManager.default.createDirectory(atPath: scope + "/" + f, withIntermediateDirectories: true) }
        let r = PortRegistry(markdown: Self.registryText.replacingOccurrences(of: "~/dev", with: "~/x"), home: "/nowhere")
        let p = proc(10, "node", root: scope + "/acme", ports: [4050])
        let issues = RegistryCheck.run(r, procs: [p], scope: scope)
        XCTAssertTrue(issues.contains { $0.kind == .missingProject && $0.port == 4001 })
        XCTAssertTrue(issues.contains { $0.kind == .shared && $0.port == 4002 })
        XCTAssertFalse(issues.contains { $0.kind == .missingProject && $0.port == 4000 })
    }

    func testWrongPortForSignInApp() {
        let r = PortRegistry(markdown: Self.registryText, home: "/Users/x")
        let wrong = proc(20, "node", command: "node next dev", root: "/Users/x/dev/shop-web", ports: [3015])
        XCTAssertTrue(Insights.find([wrong], registry: r).contains { $0.kind == .wrongPort && $0.text.contains("3000") })
        let right = proc(21, "node", command: "node next dev", root: "/Users/x/dev/shop-web", ports: [3000])
        XCTAssertFalse(Insights.find([right], registry: r).contains { $0.kind == .wrongPort })
    }

    func testStackSuggestions() throws {
        let r = PortRegistry(markdown: Self.registryText, home: "/Users/x")
        let next = tmp() + "/acme"
        try FileManager.default.createDirectory(atPath: next, withIntermediateDirectories: true)
        try #"{"scripts":{"dev":"next dev","build":"next build"}}"#.write(toFile: next + "/package.json", atomically: true, encoding: .utf8)
        try "".write(toFile: next + "/pnpm-lock.yaml", atomically: true, encoding: .utf8)
        let s = StackSuggest.parts(root: next, registry: r)
        XCTAssertEqual(s.first?.command, "pnpm run dev -p 4000"); XCTAssertEqual(s.first?.port, 4000)

        let laravel = tmp() + "/payroll"
        try FileManager.default.createDirectory(atPath: laravel, withIntermediateDirectories: true)
        try "".write(toFile: laravel + "/artisan", atomically: true, encoding: .utf8)
        try #"{"require":{"laravel/octane":"^2","laravel/reverb":"^1"}}"#.write(toFile: laravel + "/composer.json", atomically: true, encoding: .utf8)
        let hr = PortRegistry(markdown: "| Port | Project | Service |\n|---|---|---|\n| 8122 | payroll | Laravel Octane app |\n| 8123 | payroll | Reverb websocket |", home: "/x")
        let l = StackSuggest.parts(root: laravel, registry: hr)
        XCTAssertEqual(l.map(\.command), ["php artisan octane:start --watch --port=8122", "php artisan reverb:start --port=8123"])

        let proc = tmp() + "/p"
        try FileManager.default.createDirectory(atPath: proc, withIntermediateDirectories: true)
        try "web: bin/rails s\n# comment\nworker: bin/jobs\n".write(toFile: proc + "/Procfile", atomically: true, encoding: .utf8)
        XCTAssertEqual(StackSuggest.parts(root: proc, registry: nil).map(\.name), ["web", "worker"])
    }

    func testStackRunnerStartsWritesLogAndRefusesBusyPort() throws {
        let d = tmp()
        StackRunner.logs = d + "/logs"
        let runner = StackRunner(file: d + "/running.json")
        XCTAssertThrowsError(try runner.start(.init(name: "web", command: "true", port: 4999), in: d) { _ in "someone" }) {
            XCTAssertEqual($0 as? StackRunner.Failure, .portTaken(4999, "someone"))
        }
        let s = try runner.start(.init(name: "web", command: "echo started-ok; sleep 20"), in: d) { _ in nil }
        defer { killpg(s.pid, SIGKILL) }
        XCTAssertNotNil(runner.started(d, "web"))
        var text = ""
        for _ in 0..<100 where !text.contains("started-ok") { usleep(50_000); text = (try? String(contentsOfFile: s.log, encoding: .utf8)) ?? "" }
        XCTAssertTrue(text.contains("started-ok"), text)
        XCTAssertNotNil(StackRunner(file: d + "/running.json").started(d, "web"), "remembered across restarts")
        XCTAssertTrue(runner.stop(s))
        for _ in 0..<60 where Stop.alive(s.key) { usleep(50_000) }
        XCTAssertNil(runner.started(d, "web"))
    }

    func testLogTailFollowsAndResets() throws {
        let f = tmp() + "/a.log"
        try "one\ntwo\n".write(toFile: f, atomically: false, encoding: .utf8)
        let t = LogTail(path: f)
        XCTAssertEqual(t.read().text, "one\ntwo\n")
        let h = try XCTUnwrap(FileHandle(forWritingAtPath: f)); h.seekToEndOfFile(); h.write(Data("three\n".utf8)); try h.close()
        XCTAssertEqual(t.read().text, "three\n")
        XCTAssertEqual(t.read().text, "")
        try "new\n".write(toFile: f, atomically: true, encoding: .utf8) // replaced, as log rotation does
        let r = t.read(); XCTAssertTrue(r.reset); XCTAssertEqual(r.text, "new\n")
        XCTAssertEqual(LogText.clean("\u{1B}[32mok\u{1B}[0m\r\nprogress 1\rprogress 2\n"), "ok\nprogress 2\n")
        XCTAssertEqual(LogText.level("[2026] production.ERROR: boom"), .error)
        XCTAssertEqual(LogText.level("warn - something"), .warning)
    }

    func testLogFinderFindsProjectLogs() throws {
        let root = tmp()
        try FileManager.default.createDirectory(atPath: root + "/storage/logs", withIntermediateDirectories: true)
        try "x".write(toFile: root + "/storage/logs/laravel.log", atomically: true, encoding: .utf8)
        XCTAssertEqual(LogFinder.sources(for: nil, root: root).map(\.name), ["storage/logs/laravel.log"])
    }

    func testProjectDatabasesFromEnvSkipSecrets() {
        let env = "APP_KEY=base64:secret\nDB_CONNECTION=pgsql\nDB_PORT=5432\nDB_DATABASE=payroll\nDB_PASSWORD=hunter2\nREDIS_PORT=6379\n"
        let r = ProjectDB.parse(env, project: "payroll")
        XCTAssertEqual(r, [.init(project: "payroll", engine: "postgresql", port: 5432, database: "payroll"), .init(project: "payroll", engine: "redis", port: 6379, database: nil)])
        XCTAssertEqual(ProjectDB.parse("DATABASE_URL=\"mysql://root:pw@127.0.0.1:3307/shop\"", project: "x").first,
                       .init(project: "x", engine: "mysql", port: 3307, database: "shop"))
        XCTAssertTrue(ProjectDB.parse("DB_CONNECTION=sqlite", project: "x").isEmpty)
    }

    func testAgentTimelineAndLeftovers() throws {
        let file = tmp() + "/agents.json"
        let t = AgentTracker(file: file)
        let agent = proc(100, "claude", root: "/dev/app", cpu: 20, start: 5)
        let server = proc(101, "node", ppid: 100, command: "node server.js", root: "/dev/app", ports: [4010], start: 6)
        let now = Date()
        t.update([AgentSession(proc: agent, tool: "Claude Code", children: [server])], now: now)
        XCTAssertEqual(t.records.first?.ports, [4010])
        XCTAssertTrue(t.leftovers([agent, server]).isEmpty, "the agent is still running")
        t.update([], now: now.addingTimeInterval(60))
        XCTAssertNotNil(t.records.first?.ended)
        let orphan = proc(101, "node", ppid: 1, command: "node server.js", root: "/dev/app", ports: [4010], start: 6)
        XCTAssertEqual(t.leftovers([orphan]).map(\.proc.pid), [101])
        t.save()
        XCTAssertEqual(AgentTracker(file: file).leftovers([orphan]).count, 1, "survives restarts")
        let scratch = proc(200, "Python", command: "Python fake.py", cwd: "/private/tmp/codex-501/x/scratchpad/fake")
        XCTAssertEqual(AgentTracker().leftovers([scratch]).first?.proc.pid, 200)
        XCTAssertFalse(AgentTracker.scratch("/Users/x/dev/app"))
    }

    func testLeftoverGoesQuietAfterTenIdleMinutes() {
        let t = AgentTracker(), now = Date()
        let idle = { (cpu: Double?) in self.proc(300, "node", command: "node server.js", cwd: "/private/tmp/codex-501/x/scratchpad/app", cpu: cpu, ports: [4020], start: 9) }
        XCTAssertNil(t.leftovers([idle(0)], now: now).first?.quietSince, "not watched long enough yet")
        XCTAssertNil(t.leftovers([idle(0.1)], now: now.addingTimeInterval(9 * 60)).first?.quietSince)
        let q = t.leftovers([idle(0.1)], now: now.addingTimeInterval(11 * 60)).first
        XCTAssertEqual(q?.quietSince, now)
        XCTAssertEqual(q?.idleFor(now: now.addingTimeInterval(25 * 60)), "25 minutes")
        XCTAssertNil(t.leftovers([idle(12)], now: now.addingTimeInterval(12 * 60)).first?.quietSince, "work resets it")
        XCTAssertNil(t.leftovers([idle(nil)], now: now.addingTimeInterval(30 * 60)).first?.quietSince, "an unknown reading is not called idle")
    }

    func testDiagnoseExplainsCommonCauses() {
        var c = Diagnose.Capture()
        var sys = SystemStats(); sys.cpu = 95; sys.pressure = 4; sys.swapUsed = 2 << 30
        let spot = proc(1, "mds_stores", cpu: 85), fat = proc(2, "Xcode", cpu: 1, memory: 9 << 30)
        let snap = Snapshot(procs: [spot, fat], system: sys, sampleMillis: 1, restricted: 0)
        c.samples = [snap, snap, snap]; c.thermal = .serious; c.swapStart = 1 << 30
        let f = Diagnose.run(c)
        XCTAssertTrue(f.contains { $0.title == "Spotlight is indexing" })
        XCTAssertTrue(f.contains { $0.title == "Memory is running short" && $0.text.contains("Xcode") })
        XCTAssertTrue(f.contains { $0.title == "The Mac is hot" })
        XCTAssertTrue(f.contains { $0.title == "Swap grew during the check" })
        XCTAssertEqual(f.first?.severity, .critical)
        var calm = Diagnose.Capture(); let quiet = Snapshot(procs: [proc(3, "zsh")], system: SystemStats(), sampleMillis: 1, restricted: 0)
        calm.samples = [quiet, quiet]
        XCTAssertEqual(Diagnose.run(calm).map(\.title), ["Nothing stands out"])
    }

    func testTrends() {
        let t = Trends(); t.busyMinutes = 5
        let start = Date()
        var found: [Insight] = []
        for m in 0...6 { found = t.update([proc(1, "node", cpu: 99)], now: start.addingTimeInterval(Double(m) * 60)) }
        XCTAssertEqual(found.map(\.kind), [.runaway])
        XCTAssertTrue(t.update([proc(1, "node", cpu: 5)], now: start.addingTimeInterval(420)).isEmpty)
        XCTAssertTrue(Trends.climbing((0..<31).map { UInt64(200 + $0 * 10) << 20 }))
        XCTAssertFalse(Trends.climbing((0..<31).map { UInt64($0 % 2 == 0 ? 200 : 900) << 20 }), "sawtooth is garbage collection, not a leak")
        let leak = Trends(); leak.climbMinutes = 10
        var l: [Insight] = []
        for m in 0...10 { l = leak.update([proc(2, "php", memory: UInt64(200 + m * 40) << 20)], now: start.addingTimeInterval(Double(m) * 60)) }
        XCTAssertEqual(l.map(\.kind), [.leak])
    }

    func testBuildTracking() {
        func cmd(_ c: String, _ name: String = "node") -> String? { BuildTracker.command(proc(1, name, command: c)) }
        XCTAssertEqual(cmd("npm run build"), "npm run build")
        XCTAssertEqual(cmd("node /a/node_modules/.bin/next build"), "next build")
        XCTAssertEqual(cmd("/opt/homebrew/bin/composer install --no-interaction", "php"), "composer install")
        XCTAssertEqual(cmd("swift build -c release", "swift-build"), "swift build")
        XCTAssertNil(cmd("node /a/node_modules/.bin/next dev"))
        XCTAssertNil(cmd("tsc --watch"))
        XCTAssertNil(cmd("node server.js"))

        let b = BuildTracker(), t0 = Date()
        let npm = proc(10, "npm", command: "npm run build", root: "/dev/a", start: UInt64(t0.timeIntervalSince1970 * 1e6))
        let next = proc(11, "node", ppid: 10, command: "node next build", root: "/dev/a", start: UInt64(t0.timeIntervalSince1970 * 1e6) + 1)
        XCTAssertTrue(b.update([npm, next], now: t0.addingTimeInterval(5)).isEmpty)
        let done = b.update([], now: t0.addingTimeInterval(42))
        XCTAssertEqual(done.map(\.command), ["npm run build"], "the nested next build is the same run")
        XCTAssertEqual(done.first?.seconds ?? 0, 42, accuracy: 0.5)
    }

    func testHistoryBuildsAndChecks() throws {
        let h = try XCTUnwrap(History(path: tmp() + "/h.sqlite")), now = Date()
        h.addBuild(.init(project: "/dev/a", command: "npm run build", started: now.addingTimeInterval(-100), seconds: 31.5))
        XCTAssertEqual(h.builds(since: now.addingTimeInterval(-3600)).first?.seconds, 31.5)
        h.addCheck("port:4000", ms: 12, status: 200); h.addCheck("port:4000", ms: nil, status: 0)
        let c = h.checks("port:4000", since: now.addingTimeInterval(-60))
        XCTAssertEqual(c.map(\.status), [200, 0]); XCTAssertNil(c[1].ms)
    }

    func testNetTopParsing() {
        let n = NetTop()
        var frames: [[NetRate]] = []
        n.onFrame = { frames.append($0) }
        n.feed(Data(",bytes_in,bytes_out,\nGoogle Chrome H.42,1000,500,\nnode.7,0,0,\n".utf8))
        n.feed(Data(",bytes_in,bytes_out,\nGoogle Chrome H.42,3000,500,\n".utf8))
        n.feed(Data("\u{4}\u{8}\u{8}time,,bytes_in,bytes_out,\r\n12:47:09.494788,Google Chrome H.42,9000,500,\r\ntime,,bytes_in,bytes_out,\r\n".utf8))
        XCTAssertEqual(frames.count, 3)
        XCTAssertGreaterThan(frames[2].first { $0.pid == 42 }?.down ?? 0, 0, "streaming format with a time column")
        XCTAssertEqual(frames[0].first { $0.pid == 42 }?.name, "Google Chrome H")
        XCTAssertGreaterThan(frames[1].first { $0.pid == 42 }?.down ?? 0, 0)
        XCTAssertEqual(Remote.peers(["5  TCP 192.168.1.4:52311 → 140.82.112.3:443", "6  TCP *:3000 listening", "7  TCP 127.0.0.1:1 → 127.0.0.1:2"]).map(\.0), ["140.82.112.3"])
    }

    func testHerdSites() throws {
        let base = tmp(); Herd.base = base
        defer { Herd.base = NSHomeDirectory() + "/Library/Application Support/Herd" }
        let valet = base + "/config/valet", parked = base + "/Herd", linked = base + "/dev/blog"
        for d in [valet + "/Sites", valet + "/Certificates", valet + "/Nginx", parked + "/shop", linked] { try FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true) }
        try #"{"paths":["\#(valet)/Sites","\#(parked)/"],"tld":"test"}"#.write(toFile: valet + "/config.json", atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(atPath: valet + "/Sites/blog", withDestinationPath: linked)
        try "".write(toFile: valet + "/Certificates/shop.test.crt", atomically: true, encoding: .utf8)
        try "fastcgi_pass unix:/x/herd82.sock;".write(toFile: valet + "/Nginx/shop.test", atomically: true, encoding: .utf8)
        let s = Herd.sites()
        XCTAssertEqual(s.map(\.name), ["blog", "shop"])
        XCTAssertEqual(s[0].path, linked); XCTAssertTrue(s[0].linked)
        XCTAssertEqual(s[1].url?.absoluteString, "https://shop.test"); XCTAssertEqual(s[1].php, "8.2")
    }

    func testIdleProjects() throws {
        let d = tmp()
        try "x".write(toFile: d + "/package.json", atomically: true, encoding: .utf8)
        let old = Date().addingTimeInterval(-200 * 86400)
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: d + "/package.json")
        XCTAssertEqual(Cleanup.idleDays(d), 200)
    }
}

final class LeftoverLiveTests: XCTestCase {
    func testRealOrphanInScratchFolderIsFound() throws {
        let scratch = NSTemporaryDirectory() + "codex-unit-\(getpid())/scratchpad"
        try FileManager.default.createDirectory(atPath: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: (scratch as NSString).deletingLastPathComponent) }
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sh"); p.arguments = ["-c", "sleep 30 >/dev/null 2>&1 & echo $!"]
        p.currentDirectoryURL = URL(fileURLWithPath: scratch)
        let out = Pipe(); p.standardOutput = out; try p.run(); p.waitUntilExit()
        let pid = Int32(String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))!
        defer { kill(pid, SIGKILL) }
        usleep(300_000)
        let s = Sampler(); _ = s.sample(); usleep(200_000)
        let procs = s.sample().procs
        let me = try XCTUnwrap(procs.first { $0.pid == pid })
        XCTAssertEqual(me.ppid, 1); XCTAssertTrue(AgentTracker.scratch(me.cwd), me.cwd)
        XCTAssertFalse(Stop.isInteractive(me), "\(me.name) \(me.path)")
        XCTAssertTrue(AgentTracker().leftovers(procs).contains { $0.proc.pid == pid })
    }
}
