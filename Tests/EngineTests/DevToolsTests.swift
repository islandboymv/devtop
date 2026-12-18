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
        // A project kept a folder deeper, with others of the same client, is still there.
        let owner = try XCTUnwrap(r.all.first { $0.port == 4001 }?.projects.first)
        try FileManager.default.createDirectory(atPath: scope + "/client/" + owner, withIntermediateDirectories: true)
        XCTAssertFalse(RegistryCheck.run(r, procs: [p], scope: scope).contains { $0.kind == .missingProject && $0.port == 4001 })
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

    func testAnAgentInstalledAsAHiddenAppIsASession() {
        func agent(_ path: String) -> Proc {
            Proc(key: ProcKey(pid: 40, start: 1), ppid: 1, uid: 501, name: "claude", label: "claude", command: "claude --resume x", path: path, cwd: "/Users/x/dev/orchard", projectRoot: "/Users/x/dev/orchard", listeners: [])
        }
        XCTAssertEqual(AgentSession.all([agent("/Users/x/.local/share/claude/versions/bundles/2.1.3/claude.app/Contents/MacOS/claude")]).count, 1)
        XCTAssertEqual(AgentSession.all([agent("/Applications/Claude.app/Contents/MacOS/claude")]).count, 0, "the desktop app isn't a session")
    }

    func testAPartDevtopStartedIsntCalledAbandoned() {
        let p = proc(50, "node", ppid: 1, root: "/Users/x/dev/orchard", ports: [4300])
        XCTAssertTrue(Insights.find([p]).contains { $0.kind == .orphan })
        XCTAssertFalse(Insights.find([p], started: [p.key]).contains { $0.kind == .orphan })
    }

    func testTheMainPartIsTheOneYouOpen() {
        func main(_ parts: [(String, UInt16?)]) -> String? { Stack(root: "/x", parts: parts.map { StackPart(name: $0.0, command: "x", port: $0.1) }).mainPart?.name }
        XCTAssertEqual(main([("api", 8100), ("web", 4000), ("admin", 4001)]), "web")
        XCTAssertEqual(main([("shop-backend", 8000), ("shop-queue", nil), ("shop-frontend", 3000)]), "shop-frontend")
        XCTAssertEqual(main([("api", 8102), ("api-reverb", 8103), ("dashboard", 4106)]), "dashboard")
        XCTAssertEqual(main([("api", 8102)]), "api"); XCTAssertNil(main([("worker", nil)]))
    }

    func testAProjectKeepsThePortItNamesItself() throws {
        func make(_ files: [String: String]) throws -> String {
            let d = tmp() + "/orchard"
            for (f, t) in files {
                try FileManager.default.createDirectory(atPath: ((d + "/" + f) as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
                try t.write(toFile: d + "/" + f, atomically: true, encoding: .utf8)
            }
            return d
        }
        let web = try make(["package.json": #"{"scripts":{"dev":"next dev -p 4303"}}"#])
        let p = StackSuggest.parts(root: web, registry: nil).first
        XCTAssertEqual(p?.port, 4303); XCTAssertEqual(p?.command, "npm run dev", "the script names it already")
        XCTAssertEqual(StackSuggest.parts(root: web, registry: nil, taken: [4303]).first?.port, 4100, "another project has it")
        XCTAssertEqual(StackSuggest.parts(root: web, registry: nil, taken: [4303], own: [4303]).first?.port, 4303, "it is listening there itself")

        let nested = try make(["package.json": #"{"scripts":{"dev":"concurrently \"npm:db\" \"npm:next-dev\"","db":"mongod","next-dev":"next dev -p 4304"}}"#])
        XCTAssertEqual(StackSuggest.parts(root: nested, registry: nil).first?.port, 4304)

        let api = try make(["artisan": "", "composer.json": #"{"require":{"laravel/reverb":"^1"}}"#, ".env": "APP_NAME=x\nSERVER_PORT=8310\n", ".env.example": "SERVER_PORT=8399\nREVERB_SERVER_PORT=8311\n"])
        XCTAssertEqual(StackSuggest.parts(root: api, registry: nil).map(\.port), [8310, 8311])

        // Each part takes the port listed for it, and one listed in other words is still the project's.
        let two = try make(["apps/collab/package.json": #"{"scripts":{"dev":"node server.js"}}"#, "apps/web/package.json": #"{"scripts":{"dev":"next dev"}}"#])
        let r = PortRegistry(markdown: "| Port | Project | Service |\n|---|---|---|\n| 4006 | orchard | web |\n| 4007 | orchard | collab websocket |", home: "/x")
        XCTAssertEqual(StackSuggest.parts(root: two, registry: r).map { "\($0.name):\($0.port ?? 0)" }, ["collab:4007", "web:4006"])
        let wordy = PortRegistry(markdown: "| Port | Project | Service |\n|---|---|---|\n| 4020 | orchard | web, sends /api to 8310 |\n| 8310 | orchard | api server |", home: "/x")
        XCTAssertEqual(StackSuggest.parts(root: api, registry: wordy).first?.port, 8310, "a description that mentions /api doesn't give the API the web port")
        let one = PortRegistry(markdown: "| Port | Project | Service |\n|---|---|---|\n| 8120 | orchard | static server |", home: "/x")
        XCTAssertEqual(StackSuggest.parts(root: web, registry: one).first?.port, 8120)
    }

    func testProjectsWithoutAPortsFileGetTheirOwnPorts() throws {
        // No PORTS.md: two Next.js projects must not both land on 3000.
        let a = tmp() + "/alpha", b = tmp() + "/beta"
        for d in [a, b] {
            try FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true)
            try #"{"scripts":{"dev":"next dev"}}"#.write(toFile: d + "/package.json", atomically: true, encoding: .utf8)
        }
        let first = StackSuggest.parts(root: a, registry: nil, taken: [4100])
        XCTAssertEqual(first.first?.port, 4101); XCTAssertEqual(first.first?.command, "npm run dev -- -p 4101")
        let second = StackSuggest.parts(root: b, registry: nil, taken: [4100, 4101])
        XCTAssertEqual(second.first?.port, 4102)

        // A registry's general range wins over one kept for a family of projects.
        let r = PortRegistry(markdown: "| Range | Use |\n|---|---|\n| 3000–3099 | Scout app frontends |\n| 4000–4099 | Everything else: frontends |", home: "/x")
        XCTAssertEqual(StackSuggest.parts(root: a, registry: r).first?.port, 4000)

        // Devtop's own list, built from saved projects, reads back as a registry.
        let list = PortRegistry.fromStacks([Stack(root: a, parts: first), Stack(root: b, parts: second)])
        XCTAssertEqual(list.owner(4101), "alpha"); XCTAssertEqual(list.owner(4102), "beta")
        XCTAssertEqual(list.ranges.map(\.ports), [StackSuggest.webRange, StackSuggest.apiRange])
    }

    func testMovingAPartToAnotherPort() {
        let next = StackPart(name: "web", command: "npm run dev -- -p 4000", port: 4000).moved(to: 4003)
        XCTAssertEqual(next.command, "npm run dev -- -p 4003"); XCTAssertEqual(next.port, 4003); XCTAssertNil(next.env)
        let bare = StackPart(name: "web", command: "npm start", port: 3000).moved(to: 4100)
        XCTAssertEqual(bare.command, "npm start"); XCTAssertEqual(bare.env?["PORT"], "4100")
        // A port that is part of a longer number is left alone.
        XCTAssertEqual(StackPart(name: "a", command: "serve --port=8000 --max 180000", port: 8000).moved(to: 8001).command, "serve --port=8001 --max 180000")
    }

    func testFileReferencesInLogs() {
        let root = "/p"
        let files: Set<String> = ["/p/src/app/page.tsx", "/p/app/Http/Kernel.php", "/p/api/main.py", "/p/web/src/x.ts"]
        let has: (String) -> Bool = { files.contains($0) }
        let next = LogText.fileRefs(" ⨯ ./src/app/page.tsx:42:7 - error TS2322", root: root, exists: has)
        XCTAssertEqual(next.map(\.path), ["/p/src/app/page.tsx"]); XCTAssertEqual(next.first?.line, 42); XCTAssertEqual(next.first?.column, 7)
        XCTAssertEqual(LogText.fileRefs("#0 /p/app/Http/Kernel.php(118): handle()", root: root, exists: has).first?.line, 118)
        XCTAssertEqual(LogText.fileRefs("  File \"/p/api/main.py\", line 12, in <module>", root: root, exists: has).first?.line, 12)
        // A part's own folder, and files that don't exist are left as plain text.
        XCTAssertEqual(LogText.fileRefs("src/x.ts:3", root: root, folders: ["web"], exists: has).first?.path, "/p/web/src/x.ts")
        XCTAssertTrue(LogText.fileRefs("node_modules/nope.js:9", root: root, exists: has).isEmpty)
    }

    func testHealthJudgement() async throws {
        var h = Health.next(nil, status: 200, ms: 40, answered: true)
        XCTAssertEqual(h.state, .ok); XCTAssertEqual(h.label, "200 · 40 ms")
        XCTAssertEqual(Health.next(h, status: 404, ms: 30, answered: true).state, .ok) // a 404 still answers
        XCTAssertEqual(Health.next(h, status: 200, ms: 2300, answered: true).state, .slow)
        // One failed check is a blip; the second confirms it and alerts once; the third doesn't alert again.
        h = Health.next(h, status: 0, ms: nil, answered: false); XCTAssertFalse(h.confirmed); XCTAssertFalse(h.shouldAlert)
        h = Health.next(h, status: 0, ms: nil, answered: false); XCTAssertTrue(h.shouldAlert); XCTAssertEqual(h.label, "Not answering")
        h = Health.next(h, status: 500, ms: 20, answered: true); XCTAssertFalse(h.shouldAlert); XCTAssertEqual(h.state, .failing(500))
        h = Health.next(h, status: 200, ms: 20, answered: true); XCTAssertEqual(h.fails, 0)

        // Against a real socket: a closed port doesn't answer.
        let closed = await Health.check(port: 1, timeout: 1)
        XCTAssertFalse(closed.answered)
        // A stuck server accepts the connection but never replies: that is not answering either.
        let fd = socket(AF_INET, SOCK_STREAM, 0); defer { close(fd) }
        var addr = sockaddr_in(); addr.sin_family = sa_family_t(AF_INET); addr.sin_addr.s_addr = inet_addr("127.0.0.1"); addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        listen(fd, 4)
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &len) } }
        let stuck = await Health.check(port: UInt16(bigEndian: addr.sin_port), timeout: 1)
        XCTAssertFalse(stuck.answered)
    }

    /// Page requests cost a dev server memory, so a healthy part is asked rarely and a problem is confirmed quickly.
    func testHealthAsksForPagesSparingly() {
        let now = Date()
        func due(_ ago: Double?, _ s: Health.State?, tries: Int = 0, own: Bool = false) -> Bool {
            Health.wantsRequest(last: ago.map { now.addingTimeInterval(-$0) }, state: s, tries: tries, ownPath: own, now: now)
        }
        XCTAssertTrue(due(nil, nil)) // just started
        XCTAssertFalse(due(15, .ok)); XCTAssertFalse(due(590, .ok)); XCTAssertTrue(due(600, .ok))
        XCTAssertFalse(due(45, .ok, own: true)); XCTAssertTrue(due(60, .ok, own: true))
        XCTAssertTrue(due(15, .failing(500), tries: 1)) // confirms it on the next round
        XCTAssertFalse(due(15, .failing(500), tries: 3)); XCTAssertTrue(due(120, .failing(500), tries: 3))
        XCTAssertTrue(due(15, .slow, tries: 1)); XCTAssertFalse(due(120, .slow, tries: 3))
        // A day of a healthy part: 144 pages, not 5,760.
        var last: Date?, asked = 0
        for i in 0..<5760 {
            let t = now.addingTimeInterval(Double(i) * 15)
            if Health.wantsRequest(last: last, state: last == nil ? nil : .ok, tries: 0, ownPath: false, now: t) { asked += 1; last = t }
        }
        XCTAssertEqual(asked, 144)
    }

    func testDatabaseChores() {
        XCTAssertEqual(DBTools.suggestedName(project: "shop-api"), "shop_api")
        XCTAssertEqual(DBTools.suggestedName(project: "2024 Site!"), "db_2024_site")
        XCTAssertTrue(DBTools.validName("shop_api")); XCTAssertFalse(DBTools.validName("shop-api")); XCTAssertFalse(DBTools.validName("x\"; DROP"))
        let pg = DBServer(id: "a", name: "Postgres", type: "PostgreSQL", version: "17", port: 5432, running: true, managed: true)
        XCTAssertEqual(DBTools.envLines(pg, database: "shop", style: .laravel).first, "DB_CONNECTION=pgsql")
        XCTAssertEqual(DBTools.envLines(pg, database: "shop", style: .url), ["DATABASE_URL=postgresql://postgres@127.0.0.1:5432/shop"])
        // Existing keys are replaced where they are; new ones go at the end; comments stay.
        let merged = DBTools.merge("APP_NAME=Shop\n# database\nDB_DATABASE=old\nexport DB_PORT=3306\n", ["DB_DATABASE=shop", "DB_PORT=5432", "DB_HOST=127.0.0.1"])
        XCTAssertEqual(merged, "APP_NAME=Shop\n# database\nDB_DATABASE=shop\nDB_PORT=5432\n\nDB_HOST=127.0.0.1\n")
        XCTAssertEqual(DBTools.merge("", ["A=1"]), "A=1\n")
    }

    /// Runs only with DEVTOP_MYSQL_BIN set to a MySQL folder (its bin/ has mysql and mysqldump) and a server on 3306
    /// that takes root without a password. Uses its own database, devtop_selftest, and drops it after.
    func testDatabaseBackupAndRestoreOnRealMySQL() throws {
        guard let bin = ProcessInfo.processInfo.environment["DEVTOP_MYSQL_BIN"] else { throw XCTSkip("set DEVTOP_MYSQL_BIN to run") }
        let s = DBServer(id: "t", name: "t", type: "MySQL", version: "", port: 3306, running: true, managed: false, binaries: bin)
        let db = "devtop_selftest", mysql = bin + "/bin/mysql"
        DBTools.folder = tmp() + "/backups"
        func sql(_ q: String, _ d: String? = nil) -> (ok: Bool, err: String) { DBTools.exec(mysql, DBTools.my(s) + (d.map { [$0] } ?? []) + ["-e", q]) }
        _ = sql("DROP DATABASE IF EXISTS \(db)")
        defer { _ = sql("DROP DATABASE IF EXISTS \(db)") }
        XCTAssertNil(DBTools.create(s, db))
        XCTAssertNotNil(DBTools.create(s, db)) // already there: the server's own message comes back
        XCTAssertTrue(sql("CREATE TABLE t (id INT); INSERT INTO t VALUES (7)", db).ok)
        let b = try DBTools.backup(s, db)
        XCTAssertGreaterThan(b.bytes, 0)
        XCTAssertTrue(sql("DELETE FROM t", db).ok)
        try DBTools.restore(s, db, from: b)
        let p = Process(); p.executableURL = URL(fileURLWithPath: mysql); p.arguments = DBTools.my(s) + ["-N", "-e", "SELECT id FROM t", db]
        let out = Pipe(); p.standardOutput = out; try p.run(); p.waitUntilExit()
        XCTAssertEqual(String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines), "7")
        XCTAssertEqual(DBTools.backups(s, db).count, 2) // the backup, and the copy taken before restoring
    }

    /// A part that sets what .env.example names needs no .env; keys it sets aren't missing (seen on a real Expo app).
    func testPartSettingsCountAsSet() throws {
        let root = tmp() + "/partenv-\(UUID().uuidString)", app = root + "/mobile"
        try FileManager.default.createDirectory(atPath: app, withIntermediateDirectories: true)
        try "EXPO_PUBLIC_API_URL=https://api.example.com\n".write(toFile: app + "/.env.example", atomically: true, encoding: .utf8)
        func env(_ parts: [StackPart]) -> ProjectHealth.Check? { ProjectHealth.all(root, parts: parts).first { $0.folder == "mobile" && $0.check.id == "env" }?.check }
        XCTAssertEqual(env([StackPart(name: "mobile", folder: "mobile", command: "npm start")])?.ok, false, "nothing sets it")
        let set = env([StackPart(name: "mobile", folder: "mobile", command: "npm start", env: ["EXPO_PUBLIC_API_URL": "http://localhost:8100"])])
        XCTAssertEqual(set?.ok, true); XCTAssertEqual(set?.fix, nil, "never offers to copy the example, which may point at production")
        try "EXPO_PUBLIC_API_URL=https://api.example.com\nSENTRY_DSN=\n".write(toFile: app + "/.env.example", atomically: true, encoding: .utf8)
        try "OTHER=1\n".write(toFile: app + "/.env", atomically: true, encoding: .utf8)
        let some = env([StackPart(name: "mobile", folder: "mobile", command: "npm start", env: ["EXPO_PUBLIC_API_URL": "x"])])
        XCTAssertEqual(some?.ok, false); XCTAssertTrue(some?.detail.contains("SENTRY_DSN") ?? false); XCTAssertFalse(some?.detail.contains("EXPO_PUBLIC") ?? true)
    }

    func testEnvCheck() throws {
        XCTAssertTrue(EnvCheck.satisfies("20.11.0", "20")); XCTAssertFalse(EnvCheck.satisfies("22.3.0", "20"))
        XCTAssertTrue(EnvCheck.satisfies("8.3.4", "^8.2")); XCTAssertFalse(EnvCheck.satisfies("8.1.0", "^8.2")); XCTAssertFalse(EnvCheck.satisfies("9.0.0", "^8.2"))
        XCTAssertTrue(EnvCheck.satisfies("18.19.0", ">=18 <21")); XCTAssertFalse(EnvCheck.satisfies("22.0.0", ">=18 <21"))
        XCTAssertTrue(EnvCheck.satisfies("8.2.10", "^8.1|^8.2")); XCTAssertTrue(EnvCheck.satisfies("3.11.4", "~3.11"))
        XCTAssertTrue(EnvCheck.satisfies("22.23.4", ">= 20.4.0")); XCTAssertFalse(EnvCheck.satisfies("18.1.0", ">= 20.4.0"))
        XCTAssertFalse(EnvCheck.satisfies("22.0.0", ">= 18 < 21"))
        XCTAssertTrue(EnvCheck.satisfies("3.12.1", "3.12")); XCTAssertFalse(EnvCheck.satisfies("3.11.9", "3.12"))

        let root = tmp() + "/envproj"
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        try "APP_NAME=Shop\n# mail\nMAIL_HOST=localhost\nSTRIPE_KEY=\n".write(toFile: root + "/.env.example", atomically: true, encoding: .utf8)
        try "v20.11\n".write(toFile: root + "/.nvmrc", atomically: true, encoding: .utf8)
        try #"{"require":{"php":"^8.2"}}"#.write(toFile: root + "/composer.json", atomically: true, encoding: .utf8)
        var r = EnvCheck.check(root) { $0 == "node" ? "22.3.0" : "8.3.1" }
        XCTAssertFalse(r.hasEnv); XCTAssertFalse(r.ok)
        try "APP_NAME=Mine\n".write(toFile: root + "/.env", atomically: true, encoding: .utf8)
        r = EnvCheck.check(root) { $0 == "node" ? "22.3.0" : "8.3.1" }
        XCTAssertEqual(r.missing, ["MAIL_HOST", "STRIPE_KEY"])
        XCTAssertEqual(r.versions.map(\.tool), ["node", "php"])
        XCTAssertFalse(r.versions[0].ok); XCTAssertTrue(r.versions[1].ok)
        XCTAssertEqual(EnvCheck.exampleLines(root, ".env.example", keys: r.missing), ["MAIL_HOST=localhost", "STRIPE_KEY="])
    }

    func testQuickTunnelAddress() {
        let out = "2026-12-07T10:00:00Z INF |  Your quick Tunnel has been created! Visit it at (it may take some time to be reachable):  |\n2026-12-07T10:00:00Z INF |  https://shiny-river-cat-42.trycloudflare.com                                               |"
        XCTAssertEqual(QuickTunnel.address(in: out)?.absoluteString, "https://shiny-river-cat-42.trycloudflare.com")
        XCTAssertNil(QuickTunnel.address(in: "INF Requesting new quick Tunnel on trycloudflare.com..."))
    }

    func testExitStatus() {
        XCTAssertFalse(StackRunner.Exit(status: 0).crashed)
        let code = StackRunner.Exit(status: 1 << 8)
        XCTAssertTrue(code.crashed); XCTAssertEqual(code.summary, "Exited with code 1")
        let killed = StackRunner.Exit(status: SIGKILL)
        XCTAssertTrue(killed.crashed); XCTAssertEqual(killed.signal, SIGKILL)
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

    func testRemembersWhichAgentsWorkedOnAProject() throws {
        let dir = NSTemporaryDirectory() + "agents-\(UUID().uuidString)", root = "/dev/kiln.app/my_shop", now = Date()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let t = AgentTracker(file: dir + "/agents.json")
        func session(_ tool: String, cpu: Double) -> AgentSession { AgentSession(proc: proc(7, tool, cwd: root, root: root, cpu: cpu, start: 5), tool: tool, children: []) }
        t.update([session("Codex", cpu: 20)], now: now.addingTimeInterval(-9 * 86400))
        t.update([session("Codex", cpu: 0)], now: now.addingTimeInterval(-9 * 86400 + 500)) // idle isn't work
        t.update([]); t.save()
        let claude = dir + "/claude", sessions = claude + "/-dev-kiln-app-my-shop"
        try FileManager.default.createDirectory(atPath: sessions, withIntermediateDirectories: true)
        XCTAssertEqual(AgentUse.last(root, log: AgentUse.read(dir + "/agents-used.json"), claude: claude).map(\.tool), ["Codex"])
        FileManager.default.createFile(atPath: sessions + "/a.jsonl", contents: Data())
        // A new tracker (Devtop restarted) keeps it.
        let used = AgentUse.last(root, log: AgentTracker(file: dir + "/agents.json").uses, claude: claude)
        XCTAssertEqual(used.map(\.tool), ["Claude Code", "Codex"])
        XCTAssertEqual(used[1].at.timeIntervalSince(now), -9 * 86400, accuracy: 1)
        XCTAssertEqual(AgentUse.last("/dev/kiln.app/other", log: t.uses, claude: claude), [])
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

    /// Half a gigabyte an hour is too slow for the half-hour climb, and still reaches 12 GB in a day.
    func testSlowGrowthOfADevServerIsNoticed() {
        let t = Trends(); t.largeSize = 4 << 30
        let start = Date(timeIntervalSince1970: 1_765_000_000)
        var saved: [ProcKey: UInt64] = [:]
        t.settledChanged = { saved = $0 }
        func at(_ minutes: Int, _ mb: Int, _ trends: Trends, root: String? = "/dev/orchard") -> [Insight] {
            trends.update([proc(1, "node", cwd: "/dev/orchard/apps/shop", root: root, memory: UInt64(mb) << 20, ports: [4100], start: UInt64(start.timeIntervalSince1970 * 1e6))], now: start.addingTimeInterval(Double(minutes) * 60))
        }
        var first: Int?
        for m in 0...600 where first == nil { if !at(m, 800 + m * 8, t).isEmpty { first = m } }
        // 4 GB is reached at 412 minutes, and has to last five.
        XCTAssertEqual(first, 417)
        XCTAssertEqual(saved.values.map { $0 >> 20 }, [880])
        // After Devtop restarts, it's still measured from the size it settled at.
        let again = Trends(); again.largeSize = 4 << 30; again.settled = saved
        _ = at(600, 5000, again)
        XCTAssertEqual(at(606, 5000, again).first?.title, "shop in orchard has grown to 4.9 GB")
        // Big from the start (a local model, say) or not a project's: nothing to say.
        let big = Trends(); big.largeSize = 4 << 30
        for m in 0...60 { XCTAssertTrue(at(m, 6000, big).isEmpty) }
        let other = Trends(); other.largeSize = 4 << 30
        for m in 0...30 { XCTAssertTrue(at(m, m < 15 ? 500 : 6000, other, root: nil).allSatisfy { $0.title.contains("climbed") }) }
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
